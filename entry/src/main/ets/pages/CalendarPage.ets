import { router, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { notifyDataChanged } from '../services/DataRefreshBus';
import { FontSize, Layout, Radius, ShadowToken, Typography, Weight, getThemeAccent } from '../constants/DesignTokens';

const DOMAIN = 0x0006;
const TAG = 'CalendarPage';

interface DayCell {
  day: number;       // 1-31；0 表示空白格
  key: string;
  isToday: boolean;
  isSelected: boolean;
  dots: ResourceColor[];
  hasItems: boolean;
}

interface AgendaRow {
  id: number;
  notificationId: number;
  title: string;
  dueLabel: string;
  category: string;
  color: ResourceColor;
}

/**
 * R22（第四优先级）：日历视图。
 *   - 月/日视图切换；
 *   - 日期格子下方彩色小圆点标记日程（按分类着色，最多 3 个）；
 *   - 点击日期选中，并在下方显示当日日程；日视图放大展示所选日期。
 * 数据来自 IntelligenceDao.getAll()，按 dueTime 归日；无截止时间但当天产生的记录以浅色点标记。
 */
@Entry
@ComponentV2
export struct CalendarPage {
  @Param themeAccent: string = '#6D28A6';
  @Local viewMode: string = 'month'; // month | day
  @Local year: number = 2026;
  @Local month: number = 11;         // 1-12
  @Local selectedDay: number = 1;
  @Local cells: DayCell[] = [];
  @Local agenda: AgendaRow[] = [];
  @Local totalMarked: number = 0;
  /** R23：嵌入 ItemsPage「待办·日历」视图时为 true——宿主已做顶部让位与视图切换，跳过自身返回行/让位 */
  @Param embedded: boolean = false;
  /** R25：系统底部避让（vp），由 Index @Provider 下发 */
  @Consumer('bottomInset') bottomInset: number = 0;
  /** R23：日历内新建日程（悬浮按钮 + 轻量弹层，不跳二级页） */
  @Local showCreate: boolean = false;
  @Local newTitle: string = '';

  private items: IntelligenceItem[] = [];
  private dao: IntelligenceDao = new IntelligenceDao();
  private navStack: NavPathStack = new NavPathStack();

  async aboutToAppear(): Promise<void> {
    const now: Date = new Date();
    this.year = now.getFullYear();
    this.month = now.getMonth() + 1;
    this.selectedDay = now.getDate();
    await this.loadData();
    this.rebuild();
    hilog.info(DOMAIN, TAG, 'calendar open %{public}d-%{public}d items=%{public}d',
      this.year, this.month, this.items.length);
  }

  private async loadData(): Promise<void> {
    try {
      this.items = await this.dao.getAll();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'load failed: %{public}s', String(error));
      this.items = [];
    }
  }

  /** 归日键：YYYY-MM-DD */
  private dateKey(y: number, m: number, d: number): string {
    const pad = (n: number): string => n < 10 ? '0' + n : String(n);
    return String(y) + '-' + pad(m) + '-' + pad(d);
  }

  private categoryColor(category: IntelligenceCategory): ResourceColor {
    switch (category) {
      case IntelligenceCategory.TODO:
        return $r('app.color.color_todo_accent');
      case IntelligenceCategory.IMPORTANT:
        return $r('app.color.color_tag_important');
      case IntelligenceCategory.MENTION_ME:
        return $r('app.color.color_tag_mention');
      default:
        return $r('app.color.color_tag_other');
    }
  }

  /** 当月每个格子的圆点：dueTime 归日（彩色）；无 dueTime 但当天产生 → 浅色点 */
  private dotsForDay(y: number, m: number, d: number): ResourceColor[] {
    const key: string = this.dateKey(y, m, d);
    const dots: ResourceColor[] = [];
    let created: boolean = false;
    for (let i = 0; i < this.items.length; i++) {
      const item = this.items[i];
      const due: string = (item.dueTime ?? '').trim();
      if (due.length >= 10 && due.substring(0, 10) === key) {
        dots.push(this.categoryColor(item.category));
      } else if (due.length === 0 && item.timestamp > 0) {
        const t: Date = new Date(item.timestamp);
        if (t.getFullYear() === y && t.getMonth() + 1 === m && t.getDate() === d) {
          created = true;
        }
      }
      if (dots.length >= 3) {
        break;
      }
    }
    if (dots.length === 0 && created) {
      // R23：无截止时间的「当天产生」标记原来用 tag_other_bg（几乎与白底同色），改浅灰蓝更可见
      dots.push(this.themeAccent);
    }
    return dots;
  }

  /** R23：把「选中日期 09:00」作为默认时间，在日历里直接落一条日程 */
  private async createSchedule(): Promise<void> {
    const title: string = this.newTitle.trim();
    if (title.length === 0) {
      return;
    }
    try {
      const mm: string = this.month < 10 ? '0' + this.month.toString() : this.month.toString();
      const dd: string = this.selectedDay < 10 ? '0' + this.selectedDay.toString() : this.selectedDay.toString();
      const item: IntelligenceItem = new IntelligenceItem();
      item.category = IntelligenceCategory.TODO;
      item.hasAction = true;
      item.actionItem = title;
      item.summary = '日历新建日程';
      item.dueTime = this.year.toString() + '-' + mm + '-' + dd + 'T09:00';
      item.confidence = 1;
      item.processSource = 'rule';
      item.timestamp = Date.now();
      item.isRead = true;
      item.priority = 0;
      item.appName = '日历';
      await this.dao.insert(item);
      this.showCreate = false;
      this.newTitle = '';
      notifyDataChanged();
      await this.loadData();
      this.rebuild();
      hilog.info(DOMAIN, TAG, 'schedule created on %{public}s', item.dueTime);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'create schedule failed: %{public}s', String(error));
    }
  }

  private rebuild(): void {
    const first: Date = new Date(this.year, this.month - 1, 1);
    // 周一起始：getDay() 0=周日 → shift 后 0=周一
    const shift: number = (first.getDay() + 6) % 7;
    const daysInMonth: number = new Date(this.year, this.month, 0).getDate();
    const today: Date = new Date();
    const cells: DayCell[] = [];
    for (let i = 0; i < shift; i++) {
      cells.push({ day: 0, key: 'pad' + i, isToday: false, isSelected: false, dots: [], hasItems: false });
    }
    for (let d = 1; d <= daysInMonth; d++) {
      const dots: ResourceColor[] = this.dotsForDay(this.year, this.month, d);
      cells.push({
        day: d,
        key: this.dateKey(this.year, this.month, d),
        isToday: today.getFullYear() === this.year && today.getMonth() + 1 === this.month && today.getDate() === d,
        isSelected: d === this.selectedDay,
        dots: dots,
        hasItems: dots.length > 0
      });
    }
    while (cells.length % 7 !== 0) {
      cells.push({ day: 0, key: 'tail' + cells.length, isToday: false, isSelected: false, dots: [], hasItems: false });
    }
    this.cells = cells;
    this.totalMarked = cells.filter((c: DayCell): boolean => c.hasItems).length;
    this.rebuildAgenda();
  }

  private rebuildAgenda(): void {
    const key: string = this.dateKey(this.year, this.month, this.selectedDay);
    const rows: AgendaRow[] = [];
    for (let i = 0; i < this.items.length; i++) {
      const item = this.items[i];
      const due: string = (item.dueTime ?? '').trim();
      const t: Date = item.timestamp > 0 ? new Date(item.timestamp) : new Date(0);
      const sameCreated: boolean = t.getFullYear() === this.year && t.getMonth() + 1 === this.month &&
        t.getDate() === this.selectedDay;
      if ((due.length >= 10 && due.substring(0, 10) === key) || (due.length === 0 && sameCreated)) {
        rows.push({
          id: item.id,
          notificationId: item.notificationId,
          title: item.actionItem.length > 0 ? item.actionItem : item.summary,
          dueLabel: due.length >= 16 ? due.replace('T', ' ').substring(11, 16) : '全天',
          category: item.category as string,
          color: this.categoryColor(item.category)
        });
      }
    }
    this.agenda = rows;
  }

  /** 点击日程行 → 跳转条目详情（与 TodoPage.openDetail 同口径） */
  private openDetail(row: AgendaRow): void {
    router.pushUrl({
      url: 'pages/TodoDetail',
      params: {
        id: row.id,
        notificationId: row.notificationId
      }
    }).catch((error: Error) => {
      hilog.error(DOMAIN, TAG, 'open detail failed: %{public}s', String(error));
      promptAction.showToast({ message: '打开详情失败，请重试' });
    });
  }

  private changeMonth(delta: number): void {
    let m: number = this.month + delta;
    let y: number = this.year;
    if (m < 1) {
      m = 12;
      y = y - 1;
    } else if (m > 12) {
      m = 1;
      y = y + 1;
    }
    this.month = m;
    this.year = y;
    this.rebuild();
  }

  /**
   * R22-FINAL v2：左右滑动导航（任务书「月/日视图左右滑动切换」口径）。
   * 月视图：左滑下一月 / 右滑上一月；日视图：左滑下一天 / 右滑上一天（自动跨月）。
   * 实现选 PanGesture 而非 Swiper：Swiper 需预建相邻视图数据源，翻月还有
   * 跨年状态同步成本；PanGesture + changeMonth/shiftDay 语义等价且更稳。
   */
  private swipeNav(delta: number): void {
    if (this.viewMode === 'month') {
      this.changeMonth(delta);
      return;
    }
    const d: Date = new Date(this.year, this.month - 1, this.selectedDay + delta);
    this.year = d.getFullYear();
    this.month = d.getMonth() + 1;
    this.selectedDay = d.getDate();
    this.rebuild();
  }

  private selectDay(d: number): void {
    if (d <= 0) {
      return;
    }
    this.selectedDay = d;
    this.rebuild();
  }

  @Builder
  backRow() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(20)
        .fontColor([this.themeAccent])
      Text('返回')
        .fontFamily(Typography.FAMILY)
        .fontSize(14)
        .fontColor(this.themeAccent)
    }
    .width('100%')
    .padding({ left: 4, top: 8, bottom: 12 })
    .onClick(() => {
      router.back();
    })
  }

  @Builder
  modeToggle() {
    Row({ space: 8 }) {
      Text('月视图')
        .fontFamily(Typography.FAMILY)
        .fontSize(13)
        .fontWeight(this.viewMode === 'month' ? Weight.TITLE : Weight.BODY)
        .fontColor(this.viewMode === 'month' ? Color.White : $r('app.color.color_text_secondary'))
        .backgroundColor(this.viewMode === 'month' ? this.themeAccent : $r('app.color.color_bg_card'))
        .padding({ left: 18, right: 18, top: 8, bottom: 8 })
        .borderRadius(16)
        .onClick(() => {
          this.viewMode = 'month';
        })
      Text('日视图')
        .fontFamily(Typography.FAMILY)
        .fontSize(13)
        .fontWeight(this.viewMode === 'day' ? Weight.TITLE : Weight.BODY)
        .fontColor(this.viewMode === 'day' ? Color.White : $r('app.color.color_text_secondary'))
        .backgroundColor(this.viewMode === 'day' ? this.themeAccent : $r('app.color.color_bg_card'))
        .padding({ left: 18, right: 18, top: 8, bottom: 8 })
        .borderRadius(16)
        .onClick(() => {
          this.viewMode = 'day';
        })
      Blank()
    }
    .width('100%')
  }

  @Builder
  monthHeader() {
    Row() {
      Text('‹')
        .fontSize(22)
        .fontColor(this.themeAccent)
        .padding({ left: 12, right: 12, top: 4, bottom: 4 })
        .onClick(() => {
          this.changeMonth(-1);
        })
      Text(this.year + ' 年 ' + this.month + ' 月')
        .fontFamily(Typography.FAMILY)
        .fontSize(FontSize.CARD_TITLE)
        .fontWeight(Weight.TITLE)
        .fontColor($r('app.color.color_text_primary'))
      Text('›')
        .fontSize(22)
        .fontColor(this.themeAccent)
        .padding({ left: 12, right: 12, top: 4, bottom: 4 })
        .onClick(() => {
          this.changeMonth(1);
        })
      Blank()
      Text('今日')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor(this.themeAccent)
        .backgroundColor($r('app.color.color_bg_card'))
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(12)
        .onClick(() => {
          const now: Date = new Date();
          this.year = now.getFullYear();
          this.month = now.getMonth() + 1;
          this.selectedDay = now.getDate();
          this.rebuild();
        })
    }
    .width('100%')
  }

  @Builder
  weekdayRow() {
    Row() {
      ForEach(['一', '二', '三', '四', '五', '六', '日'], (w: string) => {
        Text(w)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
      }, (w: string): string => w)
    }
    .width('100%')
    .margin({ top: 6, bottom: 2 })
  }

  @Builder
  monthGrid() {
    Column({ space: 2 }) {
      // 每行 7 格；ForEach 按行分组，避免嵌套 Row 外层 ForEach 重建抖动
      ForEach(this.chunkRows(), (row: DayCell[]) => {
        Row() {
          ForEach(row, (cell: DayCell) => {
            Column({ space: 3 }) {
              Text(cell.day > 0 ? cell.day.toString() : '')
                .fontFamily(Typography.FAMILY)
                .fontSize(14)
                .fontWeight(cell.isToday ? Weight.TITLE : Weight.BODY)
                .fontColor(cell.isSelected
                  ? Color.White
                  : (cell.isToday ? this.themeAccent : $r('app.color.color_text_primary')))
                .width(36)
                .height(36)
                .borderRadius(18)
                .textAlign(TextAlign.Center)
                .backgroundColor(cell.isSelected ? this.themeAccent : Color.Transparent)
              // 彩色小圆点/横条标记日程
              Row({ space: 2 }) {
                ForEach(cell.dots, (dot: ResourceColor, idx: number) => {
                  Circle()
                    .width(7)
                    .height(7)
                    .fill(dot)
                }, (dot: ResourceColor, idx: number): string => cell.key + '_' + idx)
              }
              .height(8)
              .justifyContent(FlexAlign.Center)
            }
            .layoutWeight(1)
            .height(44)
            .justifyContent(FlexAlign.Center)
            .onClick(() => {
              this.selectDay(cell.day);
            })
          }, (cell: DayCell): string => cell.key)
        }
        .width('100%')
      }, (row: DayCell[], idx: number): string => 'row_' + idx + '_' + row.length)
    }
    .width('100%')
  }

  /** 把 cells 按 7 个一组分行（@Builder 内不适合做计算，放普通方法） */
  private chunkRows(): DayCell[][] {
    const rows: DayCell[][] = [];
    for (let i = 0; i < this.cells.length; i += 7) {
      rows.push(this.cells.slice(i, i + 7));
    }
    return rows;
  }

  @Builder
  agendaList() {
    Column({ space: 8 }) {
      Row() {
        Text(this.month + ' 月 ' + this.selectedDay + ' 日 · 日程')
          .fontFamily(Typography.FAMILY)
          .fontSize(14)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
        Blank()
        Text(this.agenda.length + ' 项')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .margin({ right: 10 })
        Text('＋ 新建')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeAccent)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(11)
          .backgroundColor($r('app.color.color_tag_todo_bg'))
          .onClick(() => {
            this.newTitle = '';
            this.showCreate = true;
          })
      }
      .width('100%')

      if (this.agenda.length === 0) {
        Text('这一天暂无日程')
          .fontFamily(Typography.FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
          .padding({ top: 8, bottom: 8 })
      } else {
        ForEach(this.agenda, (row: AgendaRow) => {
          Row({ space: 10 }) {
            Circle()
              .width(8)
              .height(8)
              .fill(row.color)
            Text(row.title)
              .fontFamily(Typography.FAMILY)
              .fontSize(13)
              .fontColor($r('app.color.color_text_primary'))
              .layoutWeight(1)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(row.dueLabel)
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(11)
              .fontColor($r('app.color.color_text_secondary'))
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('app.color.color_bg_page'))
          .borderRadius(12)
          .onClick(() => {
            this.openDetail(row);
          })
        }, (row: AgendaRow): string => row.id.toString() + '_' + row.title)
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
  }

  @Builder
  dayView() {
    Column({ space: 12 }) {
      Text(this.year + ' 年 ' + this.month + ' 月 ' + this.selectedDay + ' 日')
        .fontFamily(Typography.FAMILY)
        .fontSize(22)
        .fontWeight(Weight.TITLE)
        .fontColor($r('app.color.color_text_primary'))
        .width('100%')
      Text(this.agenda.length > 0 ? '共 ' + this.agenda.length + ' 项日程' : '暂无日程')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor($r('app.color.color_text_secondary'))
        .width('100%')
      this.agendaList()
    }
    .width('100%')
  }

  /** R23：新建日程轻量弹层（标题 + 固定日期时间 + 取消/保存） */
  @Builder
  createPanel() {
    Column() {
      Blank()
      Column({ space: 14 }) {
        Text('新建日程')
          .fontFamily(Typography.FAMILY)
          .fontSize(17)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .width('100%')
        Text(this.month + ' 月 ' + this.selectedDay + ' 日 09:00')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
        TextInput({ text: this.newTitle, placeholder: '日程标题，例如：提交季度报名表' })
          .fontSize(14)
          .height(44)
          .backgroundColor($r('app.color.color_input_bg'))
          .borderRadius(12)
          .padding({ left: 14, right: 14 })
          .caretColor(getThemeAccent())
          .onChange((value: string) => {
            this.newTitle = value;
          })
        Row({ space: 12 }) {
          Text('取消')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(14)
            .fontColor($r('app.color.color_text_secondary'))
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .height(44)
            .borderRadius(22)
            .backgroundColor($r('app.color.color_input_bg'))
            .onClick(() => {
              this.showCreate = false;
            })
          Text('保存')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(14)
            .fontWeight(Weight.TITLE)
            .fontColor(Color.White)
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .height(44)
            .borderRadius(22)
            .backgroundColor(this.newTitle.trim().length > 0
              ? this.themeAccent : $r('app.color.color_disabled'))
            .onClick(() => {
              this.createSchedule();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(20)
      .backgroundColor($r('app.color.color_bg_card'))
      .borderRadius(24)
      .onClick(() => {
        // 吞掉点击，避免穿透到遮罩把弹层关掉
      })
    }
    .width('100%')
    .height('100%')
    // R23：底部要抬过悬浮 Dock（56 + 24），否则「取消/保存」被胶囊盖住
    .padding({ left: 20, right: 20, bottom: Layout.TAB_BAR_HEIGHT + Layout.TAB_BAR_BOTTOM_MARGIN + 24 })
    .backgroundColor($r('app.color.color_scrim'))
    .onClick(() => {
      this.showCreate = false;
    })
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
    Navigation(this.navStack) {
      List({ space: 12 }) {
        ListItem() {
          Column({ space: 0 }) {
            // R23：嵌入模式下宿主（ItemsPage）已让位并提供视图切换，跳过让位与返回行
            if (!this.embedded) {
              Row().width('100%').height(Layout.CONTENT_TOP_INSET)
              this.backRow()
            }
          }
          .width('100%')
        }
        ListItem() {
          this.modeToggle()
        }
        if (this.viewMode === 'month') {
          ListItem() {
            Column({ space: 0 }) {
              this.monthHeader()
              this.weekdayRow()
              this.monthGrid()
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.color_bg_card'))
            .borderRadius(Radius.CARD)
            .shadow(ShadowToken.hearthCard)
            // R22-FINAL v2：左右滑动翻月（PanGesture，横向距离 40vp 阈值）
            .gesture(
              PanGesture({ direction: PanDirection.Horizontal, distance: 40 })
                .onActionEnd((event: GestureEvent) => {
                  if (event.offsetX < 0) {
                    this.swipeNav(1);
                  } else if (event.offsetX > 0) {
                    this.swipeNav(-1);
                  }
                })
            )
          }
        }
        ListItem() {
          if (this.viewMode === 'month') {
            this.agendaList()
          } else {
            this.dayView()
          }
        }
        // R22-FINAL v2：日视图左右滑动切换日期；月视图的当日程列表同样支持滑动翻月
        .gesture(
          PanGesture({ direction: PanDirection.Horizontal, distance: 40 })
            .onActionEnd((event: GestureEvent) => {
              if (event.offsetX < 0) {
                this.swipeNav(1);
              } else if (event.offsetX > 0) {
                this.swipeNav(-1);
              }
            })
        )
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(false)
      // R23：嵌入事项页时底部还有悬浮 Dock + 新建按钮，留白加到 168，保证日程卡能整体滚出来
      .contentEndOffset((this.embedded ? 168 : Layout.LIST_BOTTOM_CLEARANCE) + this.bottomInset)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title({ main: '日历', sub: '' })
    .titleMode(NavigationTitleMode.Mini)
    .hideTitleBar(true)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')

      if (this.showCreate) {
        this.createPanel()
      }
    }
    .width('100%')
    .height('100%')
  }
}
