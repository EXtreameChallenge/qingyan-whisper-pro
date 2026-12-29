import { emitter } from '@kit.BasicServicesKit';
import { router   , uiObserver } from '@kit.ArkUI';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { DateUtils } from '../utils/DateUtils';
import { WindowMetricsService } from '../services/WindowMetricsService';
import { subscribeDataChanged, unsubscribeDataChanged } from '../services/DataRefreshBus';
import { FontSize, Layout, Radius, ThemePalette, ThemeTone, Themes, Typography, Weight } from '../constants/DesignTokens';
import { ThemeService, COLOR_MODE_EVENT_ID, readIsDarkSync } from '../services/ThemeService';
import { AIGreetingService, InsightStats, AiTextResult } from '../services/AIGreetingService';
import { looksLikeJson } from '../utils/AiTextSanitizer';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0006;
const TAG = 'InsightsPage';
const DAYS: number = 30;
const WEEK_COLS: number = 7;
const LEGEND_ALPHA: number[] = [1.0, 0.62, 0.34];

interface DayCell {
  label: string;
  count: number;
  ratio: number;
  isToday: boolean;
  isPlaceholder: boolean;
}

/** Bento 单格数据。用数组 + ForEach（key 含数值）驱动，避免 @Builder 按值传参缓存旧值 */
interface BentoStat {
  label: string;
  value: number;
  unit: string;
  percent: boolean;
}

/** 分布条数据：来源 / 优先级共用 */
interface BarStat {
  label: string;
  count: number;
  ratio: number;
}

/**
 * R21-STEP2：数据洞察（主 Tab）
 *
 * 本轮变化：
 *  1. 从「历史页的分段选择器」提升为独立 Tab，历史页只留通知流水；
 *  2. 概览改为 Bento 2×2（待办总数 / 完成率 / 提取次数 / 连续活跃）；
 *  3. 热力图改为 7 列方形格（旧版是 7×5 固定高度 220，格子被拉成竖长方形，
 *     且 30 天只填满 4 行 2 列，视觉上像"色块错位"）；
 *  4. 新增来源分布与优先级分布；
 *  5. 每张卡都是独立 ListItem，点击进入二级详情页（真实明细，不是占位页）。
 *
 * 数据仍全部来自 `IntelligenceDao.getAll()`，不改 DAO/SQL。
 */
@ComponentV2
export struct InsightsPage {
  /** R26：统一断点状态（红线），判定收敛在 WindowMetricsService.isWideBp */
  @Env(SystemProperties.BREAK_POINT) bpInfo: uiObserver.WindowSizeLayoutBreakpointInfo;
  /** R25：系统底部避让（vp），由 Index @Provider 下发 */
  @Consumer('bottomInset') bottomInset: number = 0;
  @Local palette: ThemePalette = Themes.HEARTHLY;
  @Local tone: ThemeTone = Themes.HEARTHLY.light;
  @Local isDark: boolean = false;
  @Local loading: boolean = true;

  // ——— 概览 ———
  @Local totalAll: number = 0;
  @Local todoTotal: number = 0;
  @Local completedTotal: number = 0;
  @Local completionRate: number = 0;
  @Local extractCount: number = 0;
  @Local streakDays: number = 0;

  // ——— 30 天热力 ———
  @Local totalLast30: number = 0;
  @Local cells: DayCell[] = [];
  @Local weekRows: DayCell[][] = [];

  // ——— 时段 ———
  @Local morningShare: number = 0;
  @Local afternoonShare: number = 0;
  @Local eveningShare: number = 0;
  @Local morningCount: number = 0;
  @Local afternoonCount: number = 0;
  @Local eveningCount: number = 0;
  @Local busiestLabel: string = '—';
  @Local busiestCount: number = 0;

  // ——— 分布 ———
  @Local sourceStats: BarStat[] = [];
  @Local priorityStats: BarStat[] = [];

  @Local bentoStats: BentoStat[] = [];
  @Local timeLegend: BarStat[] = [];

  @Local insightText: string = '';
  @Local insightSource: string = 'rule';

  private last30Important: number = 0;
  private last30Mention: number = 0;
  private last30Todo: number = 0;
  private last30GroupCount: number = 0;

  private dao: IntelligenceDao = new IntelligenceDao();
  private ai: AIGreetingService = new AIGreetingService();
  private themeService: ThemeService = ThemeService.getInstance();
  private colorSubscribed: boolean = false;
  private colorEventCallback: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.refreshColorMode();
  };
  /** REWORK-D：清空数据 / 新增情报后，已挂载的洞察页立即重查统计 */
  private onDataChanged: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.loadData();
  };
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private arcCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private arcReady: boolean = false;

  async aboutToAppear(): Promise<void> {
    const ctx = this.getUIContext().getHostContext();
    if (ctx) {
      await this.themeService.init(ctx);
      this.palette = await this.themeService.getPalette();
      // COLOR_MODE_DARK = 0 / COLOR_MODE_LIGHT = 1 / NOT_SET = -1，必须用枚举比较
      this.isDark = readIsDarkSync(ctx);
    }
    this.tone = Themes.tone(this.palette, this.isDark);
    // R22-FINAL：订阅明暗档变化（本页是常驻 Tab，无 onPageShow，事件是唯一刷新通道）
    this.subscribeColorMode();
    // REWORK-D：订阅数据变更（清空 / 新增情报），统计即时重查
    subscribeDataChanged(this.onDataChanged);
    await this.loadData();
  }

  /** R22-FINAL：明暗档变化 → 重读 isDark 并刷新 tone */
  private refreshColorMode(): void {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    this.isDark = readIsDarkSync(ctx);
    this.tone = Themes.tone(this.palette, this.isDark);
  }

  private subscribeColorMode(): void {
    if (this.colorSubscribed) {
      return;
    }
    try {
      emitter.on({ eventId: COLOR_MODE_EVENT_ID }, this.colorEventCallback);
      this.colorSubscribed = true;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'subscribe color mode failed: %{public}s', String(error));
    }
  }

  aboutToDisappear(): void {
    if (this.colorSubscribed) {
      try {
        emitter.off(COLOR_MODE_EVENT_ID, this.colorEventCallback);
      } catch (error) {
        // 卸载路径不抛错
      }
      this.colorSubscribed = false;
    }
    unsubscribeDataChanged(this.onDataChanged);
  }

  async loadData(): Promise<void> {
    this.loading = true;
    try {
      const all: IntelligenceItem[] = await this.dao.getAll();
      this.computeStats(all);
      this.loading = false;
      const result: AiTextResult = await this.ai.generateInsight(this.buildInsightStats(), this.isDark);
      this.insightText = result.text;
      this.insightSource = result.source;
      this.drawArc();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'load failed: %{public}s', String(error));
      this.loading = false;
    }
  }

  private buildInsightStats(): InsightStats {
    return {
      totalLast30: this.totalLast30,
      busiestDayLabel: this.busiestLabel,
      busiestDayCount: this.busiestCount,
      eveningShare: this.eveningShare,
      morningShare: this.morningShare,
      afternoonShare: this.afternoonShare,
      todoCount: this.todoTotal,
      importantLast30: this.last30Important,
      mentionMeLast30: this.last30Mention,
      todoLast30: this.last30Todo,
      groupCount: this.last30GroupCount
    };
  }

  private computeStats(all: IntelligenceItem[]): void {
    const todayStart: number = DateUtils.getTodayStart();
    const dayMs: number = 24 * 60 * 60 * 1000;
    const startTime: number = todayStart - (DAYS - 1) * dayMs;

    const counts: number[] = [];
    for (let i = 0; i < DAYS; i++) {
      counts.push(0);
    }
    let morning: number = 0;
    let afternoon: number = 0;
    let evening: number = 0;
    let total: number = 0;
    let todo: number = 0;
    let completed: number = 0;
    let highPriority: number = 0;
    let normalPriority: number = 0;
    let imp30: number = 0;
    let mention30: number = 0;
    let todo30: number = 0;
    const groupSet: Set<string> = new Set<string>();
    // R21-REV：来源维度改为「群聊 / 私聊 / 系统」（任务书 Step 2 要求）
    // 判定口径（数据模型无 channel 字段，只能按可观测属性推断，口径已写入卡片副标题）：
    //   groupName 非空            → 群聊
    //   否则 sender 非空          → 私聊
    //   否则（两者皆空）           → 系统
    let groupChat: number = 0;
    let privateChat: number = 0;
    let systemMsg: number = 0;

    for (let i = 0; i < all.length; i++) {
      const item: IntelligenceItem = all[i];
      if (item.hasAction) {
        todo = todo + 1;
        if (item.isCompleted) {
          completed = completed + 1;
        }
      }
      if (item.priority === 1) {
        highPriority = highPriority + 1;
      } else {
        normalPriority = normalPriority + 1;
      }

      const hasGroup: boolean = item.groupName !== undefined && item.groupName !== null && item.groupName.length > 0;
      const hasSender: boolean = item.sender !== undefined && item.sender !== null && item.sender.length > 0;
      if (hasGroup) {
        groupChat = groupChat + 1;
      } else if (hasSender) {
        privateChat = privateChat + 1;
      } else {
        systemMsg = systemMsg + 1;
      }

      const ts: number = item.timestamp;
      if (ts < startTime) {
        continue;
      }
      const idx: number = Math.floor((ts - startTime) / dayMs);
      if (idx >= 0 && idx < DAYS) {
        counts[idx] = counts[idx] + 1;
        total = total + 1;
        if (item.category === IntelligenceCategory.IMPORTANT) {
          imp30 = imp30 + 1;
        } else if (item.category === IntelligenceCategory.MENTION_ME) {
          mention30 = mention30 + 1;
        } else if (item.category === IntelligenceCategory.TODO) {
          todo30 = todo30 + 1;
        }
        if (hasGroup) {
          groupSet.add(item.groupName);
        }
      }
      const hour: number = new Date(ts).getHours();
      if (hour >= 5 && hour < 11) {
        morning = morning + 1;
      } else if (hour >= 11 && hour < 18) {
        afternoon = afternoon + 1;
      } else {
        evening = evening + 1;
      }
    }

    // ——— 30 天格（含最繁忙日）———
    let maxCount: number = 0;
    let busiestIdx: number = -1;
    for (let i = 0; i < DAYS; i++) {
      if (counts[i] > maxCount) {
        maxCount = counts[i];
        busiestIdx = i;
      }
    }
    const cells: DayCell[] = [];
    for (let i = 0; i < DAYS; i++) {
      const dayTs: number = startTime + i * dayMs;
      const d: Date = new Date(dayTs);
      cells.push({
        label: (d.getMonth() + 1) + '/' + d.getDate(),
        count: counts[i],
        ratio: maxCount > 0 ? counts[i] / maxCount : 0,
        isToday: i === DAYS - 1,
        isPlaceholder: false
      });
    }
    this.cells = cells;
    this.weekRows = this.buildWeekRows(cells);

    // ——— 连续活跃天数：从今天（今天为 0 则从昨天）往前数 ———
    let streak: number = 0;
    let cursor: number = DAYS - 1;
    if (counts[cursor] === 0) {
      cursor = cursor - 1;
    }
    while (cursor >= 0 && counts[cursor] > 0) {
      streak = streak + 1;
      cursor = cursor - 1;
    }

    this.totalAll = all.length;
    this.extractCount = all.length;
    this.todoTotal = todo;
    this.completedTotal = completed;
    this.completionRate = todo > 0 ? Math.round(completed * 100 / todo) : 0;
    this.streakDays = streak;
    this.totalLast30 = total;
    this.last30Important = imp30;
    this.last30Mention = mention30;
    this.last30Todo = todo30;
    this.last30GroupCount = groupSet.size;

    const denom: number = morning + afternoon + evening;
    this.morningCount = morning;
    this.afternoonCount = afternoon;
    this.eveningCount = evening;
    this.morningShare = denom > 0 ? Math.round(morning * 100 / denom) : 0;
    this.afternoonShare = denom > 0 ? Math.round(afternoon * 100 / denom) : 0;
    this.eveningShare = denom > 0 ? Math.round(evening * 100 / denom) : 0;

    if (busiestIdx >= 0) {
      const bd: Date = new Date(startTime + busiestIdx * dayMs);
      this.busiestLabel = (bd.getMonth() + 1) + '月' + bd.getDate() + '日';
      this.busiestCount = maxCount;
    } else {
      this.busiestLabel = '—';
      this.busiestCount = 0;
    }

    const srcTotal: number = groupChat + privateChat + systemMsg;
    this.sourceStats = [
      { label: '群聊', count: groupChat, ratio: srcTotal > 0 ? groupChat / srcTotal : 0 },
      { label: '私聊', count: privateChat, ratio: srcTotal > 0 ? privateChat / srcTotal : 0 },
      { label: '系统', count: systemMsg, ratio: srcTotal > 0 ? systemMsg / srcTotal : 0 }
    ];
    const priTotal: number = highPriority + normalPriority;
    this.priorityStats = [
      { label: '重要', count: highPriority, ratio: priTotal > 0 ? highPriority / priTotal : 0 },
      { label: '普通', count: normalPriority, ratio: priTotal > 0 ? normalPriority / priTotal : 0 }
    ];

    // Bento 2×2：数值变化时 ForEach 的 key 变化 → 节点重建 → 数字保证最新
    this.bentoStats = [
      { label: '待办总数', value: todo, unit: '项', percent: false },
      { label: '完成率', value: this.completionRate, unit: '%', percent: true },
      { label: '提取次数', value: all.length, unit: '次', percent: false },
      { label: '连续活跃', value: streak, unit: '天', percent: false }
    ];
    this.timeLegend = [
      { label: '早', count: morning, ratio: this.morningShare },
      { label: '午', count: afternoon, ratio: this.afternoonShare },
      { label: '晚', count: evening, ratio: this.eveningShare }
    ];

    this.arcReady = true;
    this.drawArc();
  }

  /**
   * 把 30 天铺进 7 列日历网格：末尾（今天）对齐最后一格右侧。
   * 前置补 (7 - 30 % 7) % 7 = 5 个占位格，保证「今天」永远落在最后一行的右端，
   * 否则每行 7 个会把最后 2 天挤到单独一行左侧，看起来像色块错位。
   */
  private buildWeekRows(cells: DayCell[]): DayCell[][] {
    const lead: number = (WEEK_COLS - (cells.length % WEEK_COLS)) % WEEK_COLS;
    const padded: DayCell[] = [];
    for (let i = 0; i < lead; i++) {
      padded.push({ label: '', count: 0, ratio: 0, isToday: false, isPlaceholder: true });
    }
    for (let i = 0; i < cells.length; i++) {
      padded.push(cells[i]);
    }
    const rows: DayCell[][] = [];
    for (let r = 0; r * WEEK_COLS < padded.length; r++) {
      const row: DayCell[] = [];
      for (let c = 0; c < WEEK_COLS; c++) {
        const idx: number = r * WEEK_COLS + c;
        if (idx < padded.length) {
          row.push(padded[idx]);
        } else {
          row.push({ label: '', count: 0, ratio: 0, isToday: false, isPlaceholder: true });
        }
      }
      rows.push(row);
    }
    return rows;
  }

  /** 圆弧分布图：三层同心弧，颜色由主题强调色按透明度分层（不引入渐变 API，避免平台差异） */
  private drawArc(): void {
    const ctx: CanvasRenderingContext2D = this.arcCtx;
    const w: number = ctx.width;
    const h: number = ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    const cx: number = w / 2;
    const cy: number = h / 2;
    const radius: number = Math.min(w, h) / 2 - 18;
    const start: number = -Math.PI / 2;

    ctx.clearRect(0, 0, w, h);
    // 底环
    ctx.beginPath();
    ctx.lineWidth = 16;
    ctx.strokeStyle = this.tone.accentSoft;
    ctx.arc(cx, cy, radius, 0, Math.PI * 2);
    ctx.stroke();

    const total: number = this.morningShare + this.afternoonShare + this.eveningShare;
    if (total <= 0) {
      return;
    }
    const segs: number[] = [this.morningShare, this.afternoonShare, this.eveningShare];
    const alphas: number[] = [1.0, 0.62, 0.34];
    let cursor: number = start;
    for (let i = 0; i < segs.length; i++) {
      const sweep: number = Math.PI * 2 * segs[i] / total;
      ctx.beginPath();
      ctx.lineWidth = 16;
      ctx.strokeStyle = this.accentWithAlpha(alphas[i]);
      ctx.lineCap = 'butt';
      ctx.arc(cx, cy, radius, cursor, cursor + sweep);
      ctx.stroke();
      cursor = cursor + sweep;
    }
  }

  /** 把 #RRGGBB + alpha 拼成 #AARRGGBB，让三段弧同源不同深浅 */
  private accentWithAlpha(alpha: number): string {
    let hex: string = this.tone.accent;
    if (hex.length === 7) {
      hex = hex.substring(1);
    }
    const a: number = Math.round(alpha * 255);
    let aHex: string = a.toString(16).toUpperCase();
    if (aHex.length < 2) {
      aHex = '0' + aHex;
    }
    return '#' + aHex + hex.toUpperCase();
  }

  /** 热度映射：0 → 极淡底，1 → 主题色；给 0 值也留一点可见度，避免"空白天数"看不见边界 */
  private heatOpacity(cell: DayCell): number {
    if (cell.count === 0) {
      return 0.07;
    }
    return 0.22 + cell.ratio * 0.78;
  }

  private openDetail(type: string): void {
    router.pushUrl({ url: 'pages/InsightDetail', params: { type: type } });
  }

  /**
   * R36：AI 洞察卡片最终展示文本（渲染层最后一道防线）。
   *
   * 红线：**任何以 `{` / `[` 开头的内容都不允许进入 Text**——即便上游清洗漏了，
   * 这里也必须拦下来，改显示「AI 洞察生成异常」，绝不让原始 JSON 漏到界面上。
   */
  private insightDisplay(): string {
    if (this.loading) {
      return '正在生成洞察…';
    }
    const t: string = this.insightText.trim();
    if (t.length === 0) {
      return '暂无足够数据生成洞察。';
    }
    if (looksLikeJson(t)) {
      return '本地洞察解析异常';
    }
    return t;
  }

  /** 洞察卡片右上角来源标签：解析异常时如实标注，不冒充 AI 生成 */
  private insightSourceLabel(): string {
    if (looksLikeJson(this.insightText)) {
      return '解析异常';
    }
    return '本地规则整理';
  }

  @Builder
  secBanner() {
      // ——— 画报：近 30 天总量（整幅出血） ———
      ListItem() {
        Column({ space: 0 }) {
          Row() {
            Text('近 30 天')
              .fontFamily(Typography.FAMILY)
              .fontSize(13)
              .fontWeight(Weight.LIGHT)
              .fontColor($r('app.color.color_text_tertiary'))
              .letterSpacing(2)
            Blank()
            Text(this.loading ? '统计中…' : ('最忙 ' + this.busiestLabel))
              .fontFamily(Typography.FAMILY)
              .fontSize(FontSize.CAPTION)
              .fontWeight(Weight.LIGHT)
              .fontColor($r('app.color.color_text_tertiary'))
          }
          .width('100%')

          Row() {
            Text(this.totalLast30.toString())
              .fontFamily(Typography.NUMERAL_FAMILY)
              .fontSize(FontSize.DISPLAY)
              .fontWeight(900)
              .fontColor(this.tone.accent)
              .letterSpacing(-2)
            Column({ space: 2 }) {
              Text('条情报')
                .fontFamily(Typography.FAMILY)
                .fontSize(FontSize.BODY)
                .fontWeight(Weight.LIGHT)
                .fontColor($r('app.color.color_text_secondary'))
              Text('含本次本地提炼')
                .fontFamily(Typography.FAMILY)
                .fontSize(FontSize.MICRO)
                .fontWeight(Weight.LIGHT)
                .fontColor($r('app.color.color_text_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .margin({ left: 10, bottom: 20 })
          }
          .alignItems(VerticalAlign.Bottom)
          .width('100%')
          .margin({ top: 18 })
        }
        .width('100%')
        .padding({ left: 24, right: 24, top: 12, bottom: 26 })
        .alignItems(HorizontalAlign.Start)
        .linearGradient({
          angle: 168,
          colors: [
            [this.tone.gradientTop, 0.0],
            [this.tone.gradientMid, 0.55],
            [this.tone.gradientBottom, 1.0]
          ]
        })
      }

  }
  @Builder
  secBento() {
      // ——— Bento 2×2 概览 ———
      ListItem() {
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            ForEach(this.bentoStats.slice(0, 2), (stat: BentoStat) => {
              this.bentoCard(stat)
            }, (stat: BentoStat): string => stat.label + '_' + stat.value.toString())
          }
          .width('100%')

          Row({ space: 10 }) {
            ForEach(this.bentoStats.slice(2, 4), (stat: BentoStat) => {
              this.bentoCard(stat)
            }, (stat: BentoStat): string => stat.label + '_' + stat.value.toString())
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 20 })
      }

  }
  @Builder
  secHeatmap() {
      // ——— 30 天热力图 ———
      ListItem() {
        this.heatmapCard()
      }
      .width('calc(100% - 40vp)')
      .margin({ left: 20, right: 20, top: 10 })
      .onClick(() => {
        this.openDetail('heatmap');
      })
  }

  /** R38：卡片本体——宽屏整宽复用，窄屏两列布局按半宽复用；点击路由由外层承担 */
  @Builder
  heatmapCard() {
      Column({ space: 0 }) {
          Row() {
            Column({ space: 3 }) {
              Text('近 30 天活跃')
                .fontFamily(Typography.FAMILY)
                .fontSize(14)
                .fontWeight(Weight.TITLE)
                .fontColor($r('app.color.color_text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text('色块越深情报越多')
                .fontFamily(Typography.FAMILY)
                .fontSize(FontSize.MICRO)
                .fontWeight(Weight.LIGHT)
                .fontColor($r('app.color.color_text_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('详情 ›')
              .fontFamily(Typography.FAMILY)
              .fontSize(11)
              .maxLines(1)
              .flexShrink(0)
              .fontColor(this.tone.accent)
          }
          .width('100%')
          .margin({ bottom: 14 })

          Column({ space: 6 }) {
            ForEach(this.weekRows, (row: DayCell[], rowIndex: number) => {
              Row({ space: 6 }) {
                ForEach(row, (cell: DayCell, colIndex: number) => {
                  if (cell.isPlaceholder) {
                    // 占位格保持同宽同高但完全透明，保证列对齐（不参与视觉）
                    Column()
                      .layoutWeight(1)
                      .aspectRatio(1)
                  } else {
                    Column()
                      .layoutWeight(1)
                      .aspectRatio(1)
                      .borderRadius(7)
                      .backgroundColor(this.tone.accent)
                      .opacity(this.heatOpacity(cell))
                  }
                }, (cell: DayCell, colIndex: number): string => rowIndex.toString() + '_' + colIndex.toString())
              }
              .width('100%')
            }, (row: DayCell[], rowIndex: number): string => 'r' + rowIndex.toString())
          }
          .width('100%')
          .margin({ bottom: 12 })

          Row({ space: 6 }) {
            Text(this.cells.length > 0 ? this.cells[0].label : '')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(11)
              .fontColor($r('app.color.color_text_tertiary'))
            Blank()
            Text('今天')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(11)
              .fontColor($r('app.color.color_text_tertiary'))
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.color_bg_card'))
        .border({ width: 1, color: $r('app.color.color_card_hairline') })
        .borderRadius(Radius.CARD)
  }
  @Builder
  secDonut() {
      // ——— 时段分布（环形） ———
      ListItem() {
        this.donutCard()
      }
      .width('calc(100% - 40vp)')
      .margin({ left: 20, right: 20, top: 10 })
      .onClick(() => {
        this.openDetail('time');
      })
  }

  /** R38：卡片本体——宽屏整宽复用，窄屏两列布局按半宽复用 */
  @Builder
  donutCard() {
      Column({ space: 0 }) {
          Row() {
            Text('消息时段分布')
              .fontFamily(Typography.FAMILY)
              .fontSize(14)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('详情 ›')
              .fontFamily(Typography.FAMILY)
              .fontSize(11)
              .maxLines(1)
              .flexShrink(0)
              .fontColor(this.tone.accent)
          }
          .width('100%')

          Text('早5–11·午11–18\n晚18–5')
            .fontFamily(Typography.FAMILY)
            .fontSize(FontSize.MICRO)
            .fontWeight(Weight.LIGHT)
            .fontColor($r('app.color.color_text_tertiary'))
            .width('100%')
            .margin({ top: 3, bottom: 6 })

          Stack() {
            Canvas(this.arcCtx)
              .width('100%')
              .height(168)
              .onReady(() => {
                this.drawArc();
              })
            Column({ space: 2 }) {
              Text(this.busiestCount.toString())
                .fontFamily(Typography.NUMERAL_FAMILY)
                .fontSize(32)
                .fontWeight(900)
                .fontColor(this.tone.accent)
              Text('峰值 ' + this.busiestLabel)
                .fontFamily(Typography.FAMILY)
                .fontSize(FontSize.MICRO)
                .fontWeight(Weight.LIGHT)
                .fontColor($r('app.color.color_text_tertiary'))
            }
            .alignItems(HorizontalAlign.Center)
            .justifyContent(FlexAlign.Center)
            .height(168)
            .width('100%')
            .hitTestBehavior(HitTestMode.None)
          }
          .width('100%')

          Row({ space: 18 }) {
            ForEach(this.timeLegend, (stat: BarStat, index: number) => {
              this.legendItem(stat, index)
            }, (stat: BarStat, index: number): string => stat.label + '_' + stat.ratio.toString())
          }
          .width('100%')
          .margin({ top: 6 })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.color_bg_card'))
        .border({ width: 1, color: $r('app.color.color_card_hairline') })
        .borderRadius(Radius.CARD)
  }
  @Builder
  secSource() {
      // ——— 来源分布 ———
      ListItem() {
        this.sourceCard()
      }
      .width('calc(100% - 40vp)')
      .margin({ left: 20, right: 20, top: 10 })
      .onClick(() => {
        this.openDetail('source');
      })
  }

  /** R38：卡片本体——宽屏整宽复用，窄屏两列布局按半宽复用 */
  @Builder
  sourceCard() {
      Column({ space: 0 }) {
          Row() {
            Text('消息来源')
              .fontFamily(Typography.FAMILY)
              .fontSize(14)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('详情 ›')
              .fontFamily(Typography.FAMILY)
              .fontSize(11)
              .maxLines(1)
              .flexShrink(0)
              .fontColor(this.tone.accent)
          }
          .width('100%')
          .margin({ bottom: 4 })

          // R21-REV 诚实边界：数据模型无 channel 字段，群聊/私聊/系统由
          // 「groupName 有值 / sender 有值 / 两者皆空」推断，口径写在卡面上，
          // 不把推断结果伪装成系统直给的事实。
          Text('按会话属性推断：有群名=群聊，仅有发送者=私聊，均无=系统')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(FontSize.MICRO)
            .fontColor($r('app.color.color_text_tertiary'))
            .width('100%')
            .margin({ bottom: 12 })

          ForEach(this.sourceStats, (stat: BarStat) => {
            this.barRow(stat)
          }, (stat: BarStat): string => stat.label + '_' + stat.count.toString())
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.color_bg_card'))
        .border({ width: 1, color: $r('app.color.color_card_hairline') })
        .borderRadius(Radius.CARD)
  }
  @Builder
  secPriority() {
      // ——— 优先级分布 ———
      ListItem() {
        this.priorityCard()
      }
      .width('calc(100% - 40vp)')
      .margin({ left: 20, right: 20, top: 10 })
      .onClick(() => {
        this.openDetail('priority');
      })
  }

  /** R38：卡片本体——宽屏整宽复用，窄屏两列布局按半宽复用 */
  @Builder
  priorityCard() {
      Column({ space: 0 }) {
          Row() {
            Text('优先级')
              .fontFamily(Typography.FAMILY)
              .fontSize(14)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('详情 ›')
              .fontFamily(Typography.FAMILY)
              .fontSize(11)
              .maxLines(1)
              .flexShrink(0)
              .fontColor(this.tone.accent)
          }
          .width('100%')
          .margin({ bottom: 12 })

          ForEach(this.priorityStats, (stat: BarStat) => {
            this.barRow(stat)
          }, (stat: BarStat): string => stat.label + '_' + stat.count.toString())
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.color_bg_card'))
        .border({ width: 1, color: $r('app.color.color_card_hairline') })
        .borderRadius(Radius.CARD)
  }
  @Builder
  secAI() {
      // ——— AI 洞察 ———
      ListItem() {
        Column({ space: 8 }) {
          Row() {
            Text('数据洞察')
              .fontFamily(Typography.FAMILY)
              .fontSize(13)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
            Blank()
            Text(this.insightSourceLabel())
              .fontFamily(Typography.FAMILY)
              .fontSize(11)
              .fontWeight(Weight.LIGHT)
              .fontColor(looksLikeJson(this.insightText)
                ? $r('app.color.color_due_soon')
                : (this.insightSource === 'api' ? $r('app.color.color_success') : $r('app.color.color_text_tertiary')))
              .letterSpacing(1.2)
          }
          .width('100%')

          Text(this.insightDisplay())
            .fontFamily(Typography.FAMILY)
            .fontSize(13)
            .fontWeight(Weight.LIGHT)
            .fontColor($r('app.color.color_text_secondary'))
            .lineHeight(22)
            .width('100%')
            .maxLines(6)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('calc(100% - 40vp)')
        .padding(16)
        .backgroundColor($r('app.color.color_bg_card'))
        .border({ width: 1, color: $r('app.color.color_card_hairline') })
        .borderRadius(Radius.CARD)
        .border({ width: 0.5, color: this.tone.accent })
        .margin({ left: 20, right: 20, top: 10 })
      }
  }

  @Builder
  topInset() {
    ListItem() {
      Row().width('100%').height(Layout.CONTENT_TOP_GAP)
    }
  }

  build() {
    // R26：>= 840vp（BREAK_POINT=lg）双栏——左：概览/占比；右：趋势/明细。左右独立滚动（红线）。
    // 窄屏保持原单栏 List，内容与样式零变化（红线 2）。
    if (WindowMetricsService.isWideBp(this.bpInfo === undefined ? '' : String(this.bpInfo.widthBreakpoint))) {
      Row() {
        // R33：1:1 比例——洞察页左右各占 50%
        List({ space: 0 }) {
          this.topInset()
          this.secBanner()
          this.secBento()
          this.secDonut()
          this.secSource()
        }
    .layoutWeight(1)
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .fadingEdge(false)
        .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])

        List({ space: 0 }) {
          this.topInset()
          this.secHeatmap()
          this.secPriority()
          this.secAI()
        }
    .layoutWeight(1)
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .fadingEdge(false)
        .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      }
      .width('100%')
      .height('100%')
    } else {
      // R38：窄屏两列——画报与 Bento 概览保持整宽；来源/优先级、时段/活跃度
      // 四张明细卡两两并排（高度接近的两两配对，顶部对齐），页面长度近乎减半；
      // AI 洞察仍整宽保证长文本可读性。
      List({ space: 0 }) {
        this.topInset()
        this.secBanner()
        this.secBento()

        ListItem() {
          Row({ space: 10 }) {
            Column() {
              this.sourceCard()
            }
            .layoutWeight(1)
            .onClick(() => {
              this.openDetail('source');
            })
            Column() {
              this.priorityCard()
            }
            .layoutWeight(1)
            .onClick(() => {
              this.openDetail('priority');
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .padding({ left: 20, right: 20, top: 10 })

        ListItem() {
          Row({ space: 10 }) {
            Column() {
              this.donutCard()
            }
            .layoutWeight(1)
            .onClick(() => {
              this.openDetail('time');
            })
            Column() {
              this.heatmapCard()
            }
            .layoutWeight(1)
            .onClick(() => {
              this.openDetail('heatmap');
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .padding({ left: 20, right: 20, top: 10 })

        this.secAI()
      }
    .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(false)
      .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
  }

  @Builder
  bentoCard(stat: BentoStat) {
    Column({ space: 6 }) {
      Text(stat.label)
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor($r('app.color.color_text_tertiary'))
        .width('100%')
      Row({ space: 3 }) {
        Text(stat.value.toString())
          .fontFamily(Typography.NUMERAL_FAMILY)
          .fontSize(30)
          .fontWeight(900)
          .fontColor(this.tone.accent)
          .letterSpacing(-1)
        Text(stat.unit)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .margin({ bottom: 5 })
      }
      .alignItems(VerticalAlign.Bottom)
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    .height(96)
    .padding(14)
    .backgroundColor($r('app.color.color_bg_card'))
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .borderRadius(Radius.CARD)
  }

  /** 分布条：标签 + 数值 + 进度 */
  @Builder
  barRow(stat: BarStat) {
    Column({ space: 6 }) {
      Row() {
        Text(stat.label)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontColor($r('app.color.color_text_secondary'))
          .layoutWeight(1)
        Text(stat.count.toString())
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Column()
          .width('100%')
          .height(6)
          .borderRadius(3)
          .backgroundColor(this.tone.accentSoft)
        Column()
          .width((stat.ratio * 100) + '%')
          .height(6)
          .borderRadius(3)
          .backgroundColor(this.tone.accent)
      }
      .width('100%')
      .height(6)
    }
    .width('100%')
    .margin({ bottom: 12 })
  }

  @Builder
  legendItem(stat: BarStat, index: number) {
    Column({ space: 3 }) {
      Row({ space: 5 }) {
        Circle().width(7).height(7).fill(this.accentWithAlpha(LEGEND_ALPHA[index]))
        Text(stat.label)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
      }
      Text(stat.ratio.toString() + '%')
        .fontFamily(Typography.NUMERAL_FAMILY)
        .fontSize(15)
        .fontWeight(900)
        .fontColor($r('app.color.color_text_primary'))
      Text(stat.count.toString() + ' 条')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(11)
        .fontColor($r('app.color.color_text_tertiary'))
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }
}
