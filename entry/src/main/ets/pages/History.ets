import { IntelligenceDao } from '../database/IntelligenceDao';
import { NotificationDao } from '../database/NotificationDao';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { NotificationItem } from '../models/NotificationItem';
import { DateUtils } from '../utils/DateUtils';
import { vibrator } from '@kit.SensorServiceKit';
import { EmptyState } from '../components/EmptyState';
import { ErrorState } from '../components/ErrorState';
import { Spacing, Radius, Typography, Layout, getThemeAccent } from '../constants/DesignTokens';
import { router, promptAction } from '@kit.ArkUI';
import { notifyDataChanged, subscribeDataChanged, unsubscribeDataChanged } from '../services/DataRefreshBus';
import { emitter } from '@kit.BasicServicesKit';

/** R22：关键词胶囊（时间/地点/任务）数据结构 */
interface KeywordChip {
  label: string;
  value: string;
  bg: ResourceColor;
  fg: ResourceColor;
}

/** R22：地点后缀（报告厅/礼堂 等补充） */
const PLACE_SUFFIX: string = '会议室|教室|大厅|报告厅|办公室|图书馆|实验室|操场|食堂|礼堂|中心|大厦|广场|公园|现场|车间|门店';

/** R2-2.1.4：去掉地点残留前缀（「明天下午3点去第一会议室」曾抽成「去第一会议室」） */
function trimPlaceLead(text: string): string {
  return text.replace(/^[去到来在于赴往回至点分时]+/, '');
}

/** R22：从正文提取地点关键词（在/于 + 地点，或边界 + 地点词；时间短语不作地点） */
function extractPlaceText(text: string): string {
  const withPrefix: RegExp = new RegExp('(?:在|于|到)\\s*([一-龥A-Za-z0-9]{1,12}?(?:' + PLACE_SUFFIX + '))');
  const m1 = text.match(withPrefix);
  if (m1 && m1[1] && trimPlaceLead(m1[1]).length > 1) {
    return trimPlaceLead(m1[1]);
  }
  const loose: RegExp = new RegExp('(?:^|[，。；、\\s到])([一-龥A-Za-z]{2,8}?(?:' + PLACE_SUFFIX + '))');
  const m2 = text.match(loose);
  if (m2 && m2[1] && trimPlaceLead(m2[1]).length > 1) {
    return trimPlaceLead(m2[1]);
  }
  return '';
}

/** R22：从正文提取时间短语（今天/明天/周X/月日 + 点分） */
function extractTimeText(text: string): string {
  const re = /(?:今天|明天|后天|大后天|本周[一二三四五六日天]|下周[一二三四五六日天]|周[一二三四五六日天]|[0-9]{1,2}月[0-9]{1,2}日)(?:上午|中午|下午|晚上|凌晨)?\s*[0-9]{0,2}[:：点]?[0-9]{0,2}分?/;
  const m = text.match(re);
  return m && m[0] ? m[0].trim() : '';
}

/** R22：从正文提取任务动作短语（动词开头；或 请/需要 从句裁剪） */
function extractTaskText(text: string): string {
  const verb = /((?:提交|完成|填写|发送|参加|举行|开展|准备|确认|回复|下载|上传|打印|购买|预订|预约|签署|跟进|整理)[^，。；！？]{2,18})/;
  const m1 = text.match(verb);
  if (m1 && m1[1]) {
    return m1[1].trim();
  }
  const please = /(?:请|需要|记得|务必)([^，。；！？]{4,20})/;
  const m2 = text.match(please);
  return m2 && m2[1] ? m2[1].trim().substring(0, 16) : '';
}

/** R22：把一条流水记录提炼成 时间/地点/任务 关键词胶囊（缺项跳过）。timeText 由调用方给出。 */
function buildKeywordChips(summary: string, actionItem: string, timeText: string): KeywordChip[] {
  const chips: KeywordChip[] = [];
  const body: string = summary + ' ' + actionItem;
  // 任务：优先 actionItem（与摘要不同才单独成胶囊），否则从正文提动词短语
  let task: string = actionItem.trim();
  if (task.length === 0 || task === summary.trim()) {
    task = extractTaskText(body);
  }
  if (task.length > 0 && task !== summary.trim()) {
    chips.push({
      label: '任务', value: task,
      bg: $r('app.color.color_tag_todo_bg'), fg: $r('app.color.color_tag_todo_text')
    });
  }
  // 时间：调用方给出（dueTime/时间戳）优先，否则从正文提
  let timeVal: string = timeText.trim();
  if (timeVal.length === 0) {
    timeVal = extractTimeText(body);
  }
  if (timeVal.length > 0) {
    chips.push({
      label: '时间', value: timeVal,
      bg: $r('app.color.color_tag_other_bg'), fg: $r('app.color.color_tag_other_text')
    });
  }
  const place: string = extractPlaceText(body);
  if (place.length > 0) {
    chips.push({
      label: '地点', value: place,
      bg: $r('app.color.color_tag_mention_bg'), fg: $r('app.color.color_tag_mention_text')
    });
  }
  return chips;
}

/** R22：关键词胶囊行（正文下方）。Text + padding + backgroundColor + borderRadius，任务书口径。 */
@Builder
function KeywordChipRow(chips: KeywordChip[]) {
  if (chips.length > 0) {
    // R22-FINAL v2：Row → Flex 自动换行（任务书口径：Flex 布局，超出一行自动折行）；
    // 样式对齐任务书：padding h8/v4、borderRadius 8、浅色底小胶囊。
    // 注：Flex space 参数在本 SDK 要求 FlexSpaceOptions，间距改由 chip margin 承担。
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(chips, (chip: KeywordChip) => {
        Text(chip.label + '·' + chip.value)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor(chip.fg)
          .backgroundColor(chip.bg)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(8)
          .margin({ right: 6, bottom: 6 })
          // R23-PART4：原 maxWidth 128 + maxLines 1 会把长任务名截成「任务·提交测试报告到…」。
          // 改为允许胶囊自身换行（最多 2 行），宁可胶囊变高，也不吞掉正文。
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }, (chip: KeywordChip): string => chip.label + '_' + chip.value)
    }
    .width('100%')
  }
}

@ComponentV2
export struct HistoryComponent {
  @Local allItems: IntelligenceItem[] = [];
  @Local filteredItems: IntelligenceItem[] = [];
  @Local rawNotifications: NotificationItem[] = [];
  @Local selectedFilter: string = 'ALL';
  @Local searchText: string = '';
  @Local loadError: boolean = false;
  @Local isLoading: boolean = true;
  /** R23：嵌入 ItemsPage「历史流水」段时为 true——宿主已做顶部让位与分段头，跳过自身让位行 */
  @Param embedded: boolean = false;
  /** R25：系统底部避让（vp），由 Index @Provider 下发 */
  @Consumer('bottomInset') bottomInset: number = 0;
  private intelligenceDao: IntelligenceDao = new IntelligenceDao();
  private notificationDao: NotificationDao = new NotificationDao();

  /**
   * R2-2.1.2（体验版驳回「数据更新不及时」）：本组件是常驻 Tab 内嵌结构，没有 onPageShow，
   * 详情页/日历/AI 助理写库后只广播事件，此前无人订阅 → 历史流水停在旧数据，须切 Tab 才刷新。
   * 这里补订阅：收到 DATA_CHANGED 即重查（回调必须是同一函数引用，卸载时才能正确解绑）。
   */
  private dataChangedCallback: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.loadData();
  };

  async aboutToAppear(): Promise<void> {
    subscribeDataChanged(this.dataChangedCallback);
    await this.loadData();
  }

  aboutToDisappear(): void {
    unsubscribeDataChanged(this.dataChangedCallback);
  }

  async loadData(): Promise<void> {
    this.loadError = false;
    this.isLoading = true;
    try {
      this.allItems = await this.intelligenceDao.getHistory();
      this.rawNotifications = await this.notificationDao.getRecent(100);
      this.applyFilter();
    } catch (error) {
      // ENG-005-R2：区分「无数据」与「查询失败」，避免把故障显示成「暂无情报」
      this.loadError = true;
      console.error('Load history failed: ' + String(error));
    } finally {
      this.isLoading = false;
    }
  }

  applyFilter(): void {
    let result = this.allItems;
    if (this.selectedFilter !== 'ALL') {
      result = result.filter((item: IntelligenceItem): boolean =>
        (item.category as string) === this.selectedFilter
      );
    }
    if (this.searchText.length > 0) {
      result = result.filter((item: IntelligenceItem): boolean =>
        item.summary.includes(this.searchText) ||
        item.sender.includes(this.searchText)
      );
    }
    this.filteredItems = result;
  }

  /**
   * R21-STEP1 骨架重构：单一纵向 List。
   *
   * 旧实现是 Column > （搜索框 + 分段选择器 + 内嵌 List）+ 内嵌 InsightsPage，
   * 洞察分支把一个自带 Navigation+Scroll 的页面塞进 layoutWeight，同一屏两个滚动体，
   * 造成"洞察区滑到一半被截断/与列表互相抢占手势"。
   * R21-STEP2 起洞察已独立成 Tab，本页只保留通知流水，不再有分段选择器。
   */
  build() {
    List({ space: 12 }) {
      // R21-STEP1：顶部让位 68vp（Navigation Mini 标题栏高度）。
      // 缺少这一项时，搜索框会钻到半透明标题栏底下，与「历史」标题重叠。
      // R23：嵌入 ItemsPage 时宿主已让位，此处跳过，避免双重留白。
      if (!this.embedded) {
        ListItem() {
          Row().width('100%').height(Layout.CONTENT_TOP_INSET)
        }
      }

      // 搜索框
      ListItem() {
        TextInput({ placeholder: '搜索情报内容或发送人…' })
          .width('100%')
          .height(44)
          .backgroundColor($r('app.color.color_bg_card'))
          .borderRadius(Radius.CARD)
          .padding({ left: 16, right: 16 })
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .margin({ top: 8, bottom: 12 })
          .caretColor(getThemeAccent())
          .onChange((value: string) => {
            this.searchText = value;
            this.applyFilter();
          })
      }

      // 分类筛选
      ListItem() {
        Row({ space: 8 }) {
          FilterChip({ label: '全部', selected: this.selectedFilter === 'ALL',
            onChipClick: () => { this.selectedFilter = 'ALL'; this.applyFilter(); } })
          FilterChip({ label: '@我', selected: this.selectedFilter === 'MENTION_ME',
            onChipClick: () => { this.selectedFilter = 'MENTION_ME'; this.applyFilter(); } })
          FilterChip({ label: '待办', selected: this.selectedFilter === 'TODO',
            onChipClick: () => { this.selectedFilter = 'TODO'; this.applyFilter(); } })
          FilterChip({ label: '重要', selected: this.selectedFilter === 'IMPORTANT',
            onChipClick: () => { this.selectedFilter = 'IMPORTANT'; this.applyFilter(); } })
        }
        .width('100%')
        .margin({ bottom: 16 })
      }

      if (this.isLoading) {
        ListItem() {
          Column({ space: 12 }) {
            ForEach([0, 1, 2], (idx: number) => {
              Column({ space: 10 }) {
                Row()
                  .width('36%')
                  .height(14)
                  .borderRadius(7)
                  .backgroundColor($r('app.color.color_skeleton'))
                Row()
                  .width('100%')
                  .height(16)
                  .borderRadius(8)
                  .backgroundColor($r('app.color.color_skeleton'))
                Row()
                  .width('68%')
                  .height(12)
                  .borderRadius(6)
                  .backgroundColor($r('app.color.color_skeleton'))
              }
              .width('100%')
              .padding(16)
              .backgroundColor($r('app.color.color_bg_card'))
              .borderRadius(Radius.CARD)
            }, (idx: number): string => 'history_skeleton_' + idx)
          }
          .width('100%')
          .padding({ top: 4, bottom: 8 })
        }
      } else if (this.loadError) {
        ListItem() {
          ErrorState({
            title: '数据加载失败',
            subtitle: '本地记录读取失败，数据没有丢失，请点击重试',
            actionLabel: '重试',
            onRetry: () => { this.loadData(); }
          })
        }
      } else if (this.filteredItems.length === 0) {
        ListItem() {
          EmptyState({
            icon: $r('sys.symbol.doc_text'),
            title: this.allItems.length === 0 ? '暂无历史情报' : '没有匹配的记录',
            subtitle: this.allItems.length === 0
              ? '还没有提炼记录。在首页粘贴或分享一条群消息，本地提炼结果会显示在这里'
              : '可尝试切换上方筛选标签，或更换搜索关键词'
          })
        }
      } else {
        ForEach(this.filteredItems, (item: IntelligenceItem) => {
          ListItem() {
            HistoryCard({
              item: item,
              onSelect: (it: IntelligenceItem) => {
                this.openDetail(it);
              }
            })
          }
          .margin({ bottom: 10 })
          // R19-2 手势：左滑呼出「置顶 / 删除」，弹簧回弹
          .swipeAction({
            end: {
              builder: () => {
                this.swipeActions(item)
              }
            },
            edgeEffect: SwipeEdgeEffect.Spring
          })
        }, (item: IntelligenceItem): string =>
          // REJECT2「以此为鉴」：key 并入 priority/isCompleted，置顶/勾选后原地即时刷新星标与完成态
          item.id.toString() + '_' + item.priority.toString() + '_' + item.isCompleted.toString())

        ListItem() {
          Text('已显示 ' + this.filteredItems.length.toString() + ' / ' + this.allItems.length.toString() + ' 条')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(12)
            .fontColor($r('app.color.color_text_tertiary'))
            .textAlign(TextAlign.Center)
            .width('100%')
            .height(32)
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20 })
    .scrollBar(BarState.Off)
    // R21-BUGFIX：空态下关掉弹性回弹，避免内容不足一屏时整页上下弹
    .edgeEffect(this.filteredItems.length === 0 ? EdgeEffect.None : EdgeEffect.Spring)
    .fadingEdge(false)
    .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  /** 左滑操作区：置顶（priority 取反）/ 删除。触觉反馈与动作同点触发。
   *  R22-FINAL 质感对齐：16vp 圆角 + 88% 高度内缩 + 最右 16vp 留白（与待办页同标准）。 */
  @Builder
  swipeActions(item: IntelligenceItem) {
    Row({ space: 8 }) {
      Text('置顶')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(14)
        .fontColor(Color.White)
        .backgroundColor(getThemeAccent())
        .padding({ left: 24, right: 24 })
        .height('88%')
        .textAlign(TextAlign.Center)
        .borderRadius(16)
        .onClick(() => {
          this.onPin(item);
        })
      Text('删除')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(14)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.color_danger'))
        .padding({ left: 24, right: 24 })
        .height('88%')
        .textAlign(TextAlign.Center)
        .borderRadius(16)
        .margin({ right: 16 })
        .onClick(() => {
          this.onDelete(item);
        })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }

  /** 原始通知只有删除 */
  @Builder
  rawSwipeActions(item: NotificationItem) {
    Row({ space: 0 }) {
      Text('删除')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(14)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.color_danger'))
        .padding({ left: 24, right: 24 })
        .height('88%')
        .textAlign(TextAlign.Center)
        .borderRadius(16)
        .margin({ right: 16 })
        .onClick(() => {
          this.onDeleteRaw(item);
        })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }

  private haptic(): void {
    try {
      vibrator.startVibration(
        { type: 'preset', effectId: 'haptic.effect.soft', count: 1 },
        { usage: 'unknown' }
      );
    } catch (error) {
      // 振动失败不影响业务动作（模拟器可能不支持马达）
    }
  }

  private async onPin(item: IntelligenceItem): Promise<void> {
    this.haptic();
    try {
      await this.intelligenceDao.setPriority(item.id, item.priority > 0 ? 0 : 1);
      await this.loadData();
      notifyDataChanged();
    } catch (error) {
      console.error('pin failed: ' + String(error));
    }
  }

  private async onDelete(item: IntelligenceItem): Promise<void> {
    this.haptic();
    try {
      await this.intelligenceDao.deleteById(item.id);
      await this.loadData();
      notifyDataChanged();
    } catch (error) {
      console.error('delete failed: ' + String(error));
    }
  }

  /** 点击历史条目 → 跳转条目详情（与 TodoPage.openDetail 同口径） */
  private openDetail(item: IntelligenceItem): void {
    router.pushUrl({
      url: 'pages/TodoDetail',
      params: {
        id: item.id,
        notificationId: item.notificationId
      }
    }).catch((error: Error) => {
      console.error('Open history detail failed: ' + String(error));
      promptAction.showToast({ message: '打开详情失败，请重试' });
    });
  }

  private async onDeleteRaw(item: NotificationItem): Promise<void> {
    this.haptic();
    try {
      await this.notificationDao.deleteById(item.id);
      await this.loadData();
    } catch (error) {
      console.error('delete raw failed: ' + String(error));
    }
  }

}

@ComponentV2
struct FilterChip {
  @Param label: string = '';
  @Param selected: boolean = false;
  @Param onChipClick: () => void = () => {};

  build() {
    Text(this.label)
      .fontFamily(Typography.SANS_FAMILY)
      .fontSize(13)
      .fontColor(this.selected ? Color.White : $r('app.color.color_text_secondary'))
      .backgroundColor(this.selected ? getThemeAccent() : $r('app.color.color_bg_card'))
      .height(40)
      .padding({ left: 16, right: 16 })
      .textAlign(TextAlign.Center)
      .borderRadius(Radius.CARD)
      .onClick(() => { this.onChipClick(); })
  }
}

@ComponentV2
struct HistoryCard {
  @Param item: IntelligenceItem = new IntelligenceItem();
  @Param onSelect: (item: IntelligenceItem) => void = () => {};

  getCategoryColor(): ResourceColor {
    switch (this.item.category) {
      case IntelligenceCategory.MENTION_ME: return $r('app.color.color_tag_mention');
      case IntelligenceCategory.TODO: return $r('app.color.color_todo_accent');
      case IntelligenceCategory.IMPORTANT: return $r('app.color.color_tag_important');
      default: return $r('app.color.color_tag_other');
    }
  }

  getCategoryLabel(): string {
    switch (this.item.category) {
      case IntelligenceCategory.MENTION_ME: return '@我';
      case IntelligenceCategory.TODO: return '待办';
      case IntelligenceCategory.IMPORTANT: return '重要';
      default: return '其他';
    }
  }

  /** 今天的记录只显示时分；历史日期显示月-日 + 时分，避免跨天记录无法区分 */
  formatWhen(): string {
    if (DateUtils.isToday(this.item.timestamp)) {
      return DateUtils.formatTime(this.item.timestamp);
    }
    return DateUtils.formatDate(this.item.timestamp) + ' ' + DateUtils.formatTime(this.item.timestamp);
  }

  build() {
    Row({ space: 12 }) {
      Text(this.getCategoryLabel())
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor(Color.White)
        .backgroundColor(this.getCategoryColor())
        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
        .borderRadius(6)

      Column({ space: 4 }) {
        Text(this.item.summary)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontColor($r('app.color.color_text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        // R22：正文下方渲染 时间/地点/任务 关键词胶囊
        KeywordChipRow(buildKeywordChips(this.item.summary, this.item.actionItem,
          this.item.dueTime.length >= 16 ? this.item.dueTime.replace('T', ' ').substring(5, 16) : ''))

        Row({ space: 8 }) {
          Text(this.item.appName)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
          Blank()
          Text(this.formatWhen())
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // 置顶标识：priority=1 时显示实心星标（对齐待办页星标口径）
      if (this.item.priority === 1) {
        SymbolGlyph($r('sys.symbol.star_fill'))
          .fontSize(16)
          .fontColor([$r('app.color.color_due_soon')])
      }
    }
    .width('100%')
    .padding(Spacing.MD)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .onClick(() => {
      this.onSelect(this.item);
    })
  }
}

@ComponentV2
struct RawNotificationCard {
  @Param item: NotificationItem = new NotificationItem();

  build() {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        if (this.item.title) {
          Text(this.item.title)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.color_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }

        Text(this.item.content)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontColor($r('app.color.color_text_secondary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        // R22：原始流水同样挂关键词胶囊（时间/地点/任务 从标题+正文提取）
        KeywordChipRow(buildKeywordChips(this.item.title + ' ' + this.item.content, '',
          DateUtils.formatTime(this.item.timestamp)))

        Row({ space: 8 }) {
          Text(this.item.appName)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
          Blank()
          Text(DateUtils.formatTime(this.item.timestamp))
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(Spacing.MD)
    .backgroundColor($r('app.color.color_bg_card'))
        .borderRadius(Radius.CARD)
  }
}
