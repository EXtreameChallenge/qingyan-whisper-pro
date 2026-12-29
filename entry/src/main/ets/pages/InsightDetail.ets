import { router, TextModifier } from '@kit.ArkUI';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { IntelligenceItem } from '../models/IntelligenceItem';
import { DateUtils } from '../utils/DateUtils';
import { Layout, Radius, Typography, Weight, getThemeAccent, ThemeTone, ThemePalette, Themes } from '../constants/DesignTokens';
import { ThemeService, readIsDarkSync } from '../services/ThemeService';
import { EmptyState } from '../components/EmptyState';
import { ErrorState } from '../components/ErrorState';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0006;
const TAG = 'InsightDetail';
const DAYS: number = 30;

interface DayRow {
  label: string;
  weekday: string;
  count: number;
  ratio: number;
}

interface TypeTab {
  key: string;
  label: string;
}

/**
 * V7 洞察明细（L2）：活跃度 / 时段 / 来源 / 优先级四类切换，全部统一近 30 天口径。
 * 所有数字实时聚合自 IntelligenceDao.getAll()，不写死演示分布。
 */
@Entry
@ComponentV2
export struct InsightDetail {
  @Local pageTitle: string = '活跃度明细';
  @Local pageSub: string = '近 30 天 · 逐日提炼量';
  @Local dayRows: DayRow[] = [];
  @Local morningCount: number = 0;
  @Local afternoonCount: number = 0;
  @Local eveningCount: number = 0;
  @Local apiCount: number = 0;
  @Local ruleCount: number = 0;
  @Local legacyCount: number = 0;
  @Local highPriority: number = 0;
  @Local normalPriority: number = 0;
  @Local total: number = 0;
  @Local peakCount: number = 0;
  @Local loading: boolean = true;
  @Local loadError: boolean = false;
  @Local type: string = 'heatmap';
  @Local actionBg: string = '#5A3CD6';
  @Local onAction: string = '#FFFFFF';

  private allItems: IntelligenceItem[] = [];
  private dao: IntelligenceDao = new IntelligenceDao();
  private themeService: ThemeService = ThemeService.getInstance();
  private navStack: NavPathStack = new NavPathStack();
  private mainTitleModifier: TextModifier = new TextModifier();
  private subTitleModifier: TextModifier = new TextModifier();
  private tabs: TypeTab[] = [
    { key: 'heatmap', label: '活跃度' },
    { key: 'time', label: '时段' },
    { key: 'source', label: '来源' },
    { key: 'priority', label: '优先级' }
  ];

  async aboutToAppear(): Promise<void> {
    this.mainTitleModifier.fontFamily(Typography.SANS_FAMILY);
    this.mainTitleModifier.fontSize(24);
    this.subTitleModifier.fontFamily(Typography.SANS_FAMILY);
    this.subTitleModifier.fontSize(12);

    try {
      const hostCtx = this.getUIContext().getHostContext();
      if (hostCtx) {
        await this.themeService.init(hostCtx);
        const palette: ThemePalette = await this.themeService.getPalette();
        const tone: ThemeTone = Themes.tone(palette, readIsDarkSync(hostCtx));
        this.actionBg = tone.actionBg;
        this.onAction = tone.onAction;
      }
    } catch (error) {
      // 主题读取失败沿用默认 violet 主按钮色
    }

    try {
      const params = router.getParams() as Record<string, Object>;
      if (params && typeof params['type'] === 'string' && this.isValidType(params['type'] as string)) {
        this.type = params['type'] as string;
      }
    } catch (error) {
      // 无参数或参数异常时默认活跃度
    }
    this.applyTitle();
    await this.load();
  }

  private isValidType(value: string): boolean {
    return value === 'heatmap' || value === 'time' || value === 'source' || value === 'priority';
  }

  private selectType(next: string): void {
    if (!this.isValidType(next) || next === this.type) {
      return;
    }
    this.type = next;
    this.applyTitle();
    if (!this.loadError) {
      this.applyStats(this.allItems);
    }
  }

  private applyTitle(): void {
    if (this.type === 'time') {
      this.pageTitle = '时段明细';
      this.pageSub = '近 30 天 · 早 5–11 · 午 11–18 · 晚 18–5';
    } else if (this.type === 'source') {
      this.pageTitle = '来源明细';
      this.pageSub = '近 30 天 · 每条情报由谁提炼';
    } else if (this.type === 'priority') {
      this.pageTitle = '优先级明细';
      this.pageSub = '近 30 天 · 重要 / 普通 的构成';
    } else {
      this.pageTitle = '活跃度明细';
      this.pageSub = '近 30 天 · 逐日提炼量';
    }
  }

  async load(): Promise<void> {
    this.loading = true;
    this.loadError = false;
    try {
      const all: IntelligenceItem[] = await this.dao.getAll();
      this.allItems = all;
      this.applyStats(all);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'load failed: %{public}s', String(error));
      this.loadError = true;
    } finally {
      this.loading = false;
    }
  }

  /** 四类统计统一截到 [近30天起点, 明日零点) 窗口内聚合 */
  private applyStats(all: IntelligenceItem[]): void {
    const todayStart: number = DateUtils.getTodayStart();
    const dayMs: number = 24 * 60 * 60 * 1000;
    const startTime: number = todayStart - (DAYS - 1) * dayMs;
    const endTime: number = todayStart + dayMs;
    const counts: number[] = [];
    for (let i = 0; i < DAYS; i++) {
      counts.push(0);
    }
    let morning: number = 0;
    let afternoon: number = 0;
    let evening: number = 0;
    let api: number = 0;
    let rule: number = 0;
    let legacy: number = 0;
    let high: number = 0;
    let normal: number = 0;
    let total: number = 0;
    const weekNames: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

    for (let i = 0; i < all.length; i++) {
      const item: IntelligenceItem = all[i];
      const ts: number = item.timestamp;
      if (ts < startTime || ts >= endTime) {
        continue;
      }
      total = total + 1;
      const idx: number = Math.floor((ts - startTime) / dayMs);
      if (idx >= 0 && idx < DAYS) {
        counts[idx] = counts[idx] + 1;
      }
      const hour: number = new Date(ts).getHours();
      if (hour >= 5 && hour < 11) {
        morning = morning + 1;
      } else if (hour >= 11 && hour < 18) {
        afternoon = afternoon + 1;
      } else {
        evening = evening + 1;
      }
      if (item.processSource === 'api') {
        api = api + 1;
      } else if (item.processSource === 'rule') {
        rule = rule + 1;
      } else {
        legacy = legacy + 1;
      }
      if (item.priority === 1) {
        high = high + 1;
      } else {
        normal = normal + 1;
      }
    }

    let max: number = 0;
    for (let i = 0; i < DAYS; i++) {
      if (counts[i] > max) {
        max = counts[i];
      }
    }
    const rows: DayRow[] = [];
    // 倒序：今天在最上面
    for (let i = DAYS - 1; i >= 0; i--) {
      const d: Date = new Date(startTime + i * dayMs);
      rows.push({
        label: (d.getMonth() + 1) + ' 月 ' + d.getDate() + ' 日',
        weekday: i === DAYS - 1 ? '今天' : weekNames[d.getDay()],
        count: counts[i],
        ratio: max > 0 ? counts[i] / max : 0
      });
    }
    this.dayRows = rows;
    this.total = total;
    this.peakCount = max;
    this.morningCount = morning;
    this.afternoonCount = afternoon;
    this.eveningCount = evening;
    this.apiCount = api;
    this.ruleCount = rule;
    this.legacyCount = legacy;
    this.highPriority = high;
    this.normalPriority = normal;
  }

  @Builder
  typeSwitcher() {
    Row({ space: 4 }) {
      ForEach(this.tabs, (tab: TypeTab) => {
        Text(tab.label)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontWeight(this.type === tab.key ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.type === tab.key ? this.onAction : $r('app.color.color_text_secondary'))
          .backgroundColor(this.type === tab.key ? this.actionBg : Color.Transparent)
          .borderRadius(14)
          .height(40)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.selectType(tab.key);
          })
      }, (tab: TypeTab): string => tab.key + '_' + this.type)
    }
    .width('100%')
    .padding(4)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(20)
  }

  @Builder
  overviewCard() {
    Row({ space: 16 }) {
      Column({ space: 4 }) {
        Text('近 30 天提炼')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
        Row({ space: 6 }) {
          Text(this.total.toString())
            .fontFamily(Typography.NUMERAL_FAMILY)
            .fontSize(34)
            .fontWeight(Weight.TITLE)
            .fontColor(this.actionBg)
          Text('条')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(14)
            .fontColor($r('app.color.color_text_secondary'))
        }
        .alignItems(VerticalAlign.Bottom)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 6 }) {
        Text('日均 ' + (this.total / DAYS).toFixed(1) + ' 条')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_primary'))
        Text('单日峰值 ' + this.peakCount + ' 条')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
  }

  build() {
    Navigation(this.navStack) {
      List({ space: 12 }) {
        ListItem() {
          Row().width('100%').height(Layout.CONTENT_TOP_INSET)
        }

        ListItem() {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(20)
              .fontColor([getThemeAccent()])
            Text('返回')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(14)
              .fontColor(getThemeAccent())
          }
          .width('100%')
          .height(44)
          .padding({ left: 4 })
          .onClick(() => {
            router.back();
          })
        }

        ListItem() {
          this.typeSwitcher()
        }

        if (this.loading) {
          ListItem() {
            Column({ space: 12 }) {
              LoadingProgress().width(36).height(36).color(this.actionBg)
              Text('正在统计近 30 天数据…')
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(13)
                .fontColor($r('app.color.color_text_tertiary'))
            }
            .width('100%')
            .height(220)
            .justifyContent(FlexAlign.Center)
          }
        } else if (this.loadError) {
          ListItem() {
            ErrorState({
              title: '统计加载失败',
              subtitle: '本地数据读取失败，数据没有丢失，请点击重试',
              actionLabel: '重试',
              onRetry: () => { this.load(); }
            })
          }
        } else if (this.total === 0) {
          ListItem() {
            EmptyState({
              icon: $r('sys.symbol.doc_text'),
              title: '近 30 天暂无情报',
              subtitle: '在首页粘贴或分享一条群消息并完成本地提炼后，这里会显示真实统计',
              actionLabel: '刷新',
              onAction: () => { this.load(); }
            })
          }
        } else {
          ListItem() {
            this.overviewCard()
          }

          if (this.type === 'heatmap') {
            ForEach(this.dayRows, (row: DayRow) => {
              ListItem() {
                Row({ space: 12 }) {
                  Column({ space: 2 }) {
                    Text(row.label)
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(14)
                      .fontColor($r('app.color.color_text_primary'))
                    Text(row.weekday)
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(11)
                      .fontColor($r('app.color.color_text_tertiary'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .width(96)

                  Stack({ alignContent: Alignment.Start }) {
                    Column()
                      .width('100%')
                      .height(8)
                      .borderRadius(4)
                      .backgroundColor($r('app.color.color_bg_card'))
                    Column()
                      .width((row.ratio * 100) + '%')
                      .height(8)
                      .borderRadius(4)
                      .backgroundColor(this.actionBg)
                  }
                  .layoutWeight(1)
                  .height(8)

                  Text(row.count.toString())
                    .fontFamily(Typography.NUMERAL_FAMILY)
                    .fontSize(15)
                    .fontWeight(Weight.TITLE)
                    .fontColor($r('app.color.color_text_primary'))
                    .width(34)
                    .textAlign(TextAlign.End)
                }
                .width('100%')
                .padding({ top: 10, bottom: 10 })
              }
            }, (row: DayRow): string => row.label)
          } else {
            ListItem() {
              Column({ space: 14 }) {
                Text('近 30 天 · 占比基于该窗口内全部 ' + this.total + ' 条记录')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(12)
                  .fontColor($r('app.color.color_text_tertiary'))
                  .width('100%')
                if (this.type === 'time') {
                  this.detailRow('早 5–11 点', this.morningCount)
                  this.detailRow('午 11–18 点', this.afternoonCount)
                  this.detailRow('晚 18–5 点', this.eveningCount)
                } else if (this.type === 'source') {
                  this.detailRow('本地提炼', this.apiCount)
                  this.detailRow('规则引擎', this.ruleCount)
                  this.detailRow('历史数据', this.legacyCount)
                } else {
                  this.detailRow('重要', this.highPriority)
                  this.detailRow('普通', this.normalPriority)
                }
              }
              .width('100%')
              .padding(16)
              .backgroundColor($r('app.color.color_bg_card'))
              .borderRadius(Radius.CARD)
            }
          }
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(false)
      .contentEndOffset(48)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title({ main: this.pageTitle, sub: this.pageSub }, {
      barStyle: BarStyle.STACK,
      mainTitleModifier: this.mainTitleModifier,
      subTitleModifier: this.subTitleModifier
    })
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  detailRow(label: string, count: number) {
    Column({ space: 8 }) {
      Row() {
        Text(label)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontColor($r('app.color.color_text_primary'))
          .layoutWeight(1)
        Text(count.toString() + ' 条 · ' + (this.total > 0 ? (count * 100 / this.total).toFixed(1) : '0.0') + '%')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Column()
          .width('100%')
          .height(8)
          .borderRadius(4)
          .backgroundColor($r('app.color.color_bg_page'))
        Column()
          .width((this.total > 0 ? (count * 100 / this.total) : 0) + '%')
          .height(8)
          .borderRadius(4)
          .backgroundColor(this.actionBg)
      }
      .width('100%')
      .height(8)
    }
    .width('100%')
  }
}
