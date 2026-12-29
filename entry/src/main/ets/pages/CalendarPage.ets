import { router, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { notifyDataChanged } from '../services/DataRefreshBus';
import { ErrorState } from '../components/ErrorState';
import { FontSize, Layout, Radius, ShadowToken, Typography, Weight, getThemeAccent, getThemeAccentSoft } from '../constants/DesignTokens';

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
  @Local createHint: string = '';
  @Local isSavingSchedule: boolean = false;
  @Local loading: boolean = true;
  @Local loadError: boolean = false;
  @Local missingDueCount: number = 0;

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
    this.loading = true;
    this.loadError = false;
    try {
      this.items = await this.dao.getAll();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'load failed: %{public}s', String(error));
      this.items = [];
      this.loadError = true;
    } finally {
      this.loading = false;
    }
  }

  private async reloadData(): Promise<void> {
    await this.loadData();
    this.rebuild();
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

  /**
   * V7 L3 新建日程：只收标题 + 所选日期，dueTime 固定 T09:00 写入本地库并立即刷新列表。
   * 空标题禁用视觉态并给出明确提示；无有效 dueTime 或写入失败均如实提示，不静默失败。
   */
  private async createSchedule(): Promise<void> {
    if (this.isSavingSchedule) {
      return;
    }
    const title: string = this.newTitle.trim();
    if (title.length === 0) {
      this.createHint = '请填写日程标题后再保存';
      promptAction.showToast({ message: '日程标题不能为空' });
      return;
    }
    const checkedDate: Date = new Date(this.year, this.month - 1, this.selectedDay);
    if (checkedDate.getFullYear() !== this.year || checkedDate.getMonth() !== this.month - 1 ||
      checkedDate.getDate() !== this.selectedDay) {
      this.createHint = '所选日期无效，请重新选择日期';
      promptAction.showToast({ message: '所选日期无效，请重新选择' });
      return;
    }
    const mm: string = this.month < 10 ? '0' + this.month.toString() : this.month.toString();
    const dd: string = this.selectedDay < 10 ? '0' + this.selectedDay.toString() : this.selectedDay.toString();
    const dueTime: string = this.year.toString() + '-' + mm + '-' + dd + 'T09:00';
    if (dueTime.length !== 16) {
      this.createHint = '未生成有效截止时间，请重新选择日期';
      promptAction.showToast({ message: '未生成有效截止时间，请重新选择日期' });
      return;
    }

    this.isSavingSchedule = true;
    this.createHint = '';
    try {
      const item: IntelligenceItem = new IntelligenceItem();
      item.category = IntelligenceCategory.TODO;
      item.hasAction = true;
      item.actionItem = title;
      item.summary = title;
      item.dueTime = dueTime;
      item.confidence = 1;
      item.processSource = 'rule';
      item.timestamp = Date.now();
      item.isRead = true;
      item.priority = 0;
      item.appName = '日历';
      await this.dao.insert(item);
      this.showCreate = false;
      this.newTitle = '';
      await this.loadData();
      this.rebuild();
      notifyDataChanged();
      promptAction.showToast({ message: '已保存本地日程（09:00）' });
      hilog.info(DOMAIN, TAG, 'schedule created on %{public}s', item.dueTime);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'create schedule failed: %{public}s', String(error));
      this.createHint = '本地日程保存失败，请重试；原列表数据未受影响';
      promptAction.showToast({ message: '保存失败，请稍后重试' });
    } finally {
      this.isSavingSchedule = false;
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
    let missingDue: number = 0;
    for (let i = 0; i < this.items.length; i++) {
      const item = this.items[i];
      const due: string = (item.dueTime ?? '').trim();
      const t: Date = item.timestamp > 0 ? new Date(item.timestamp) : new Date(0);
      const sameCreated: boolean = t.getFullYear() === this.year && t.getMonth() + 1 === this.month &&
        t.getDate() === this.selectedDay;
      if ((due.length >= 10 && due.substring(0, 10) === key) || (due.length === 0 && sameCreated)) {
        const hasTime: boolean = due.length >= 16;
        if (!hasTime) {
          missingDue = missingDue + 1;
        }
        rows.push({
          id: item.id,
          notificationId: item.notificationId,
          title: item.actionItem.length > 0 ? item.actionItem : item.summary,
          dueLabel: hasTime ? due.replace('T', ' ').substring(11, 16) : '未设时间',
          category: item.category as string,
          color: this.categoryColor(item.category)
        });
      }
    }
    this.agenda = rows;
    this.missingDueCount = missingDue;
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
    const maxDay: number = new Date(y, m, 0).getDate();
    if (this.selectedDay > maxDay) {
      this.selectedDay = maxDay;
    }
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
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(13)
        .fontWeight(this.viewMode === 'month' ? Weight.TITLE : Weight.BODY)
        .fontColor(this.viewMode === 'month' ? Color.White : $r('app.color.color_text_secondary'))
        .backgroundColor(this.viewMode === 'month' ? this.themeAccent : $r('app.color.color_bg_card'))
        .height(40)
        .padding({ left: 18, right: 18 })
        .textAlign(TextAlign.Center)
        .borderRadius(16)
        .onClick(() => {
          this.viewMode = 'month';
        })
      Text('日视图')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(13)
        .fontWeight(this.viewMode === 'day' ? Weight.TITLE : Weight.BODY)
        .fontColor(this.viewMode === 'day' ? Color.White : $r('app.color.color_text_secondary'))
        .backgroundColor(this.viewMode === 'day' ? this.themeAccent : $r('app.color.color_bg_card'))
        .height(40)
        .padding({ left: 18, right: 18 })
        .textAlign(TextAlign.Center)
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
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(22)
        .fontColor(this.themeAccent)
        .width(40)
        .height(40)
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.changeMonth(-1);
        })
      Text(this.year + ' 年 ' + this.month + ' 月')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(FontSize.CARD_TITLE)
        .fontWeight(Weight.TITLE)
        .fontColor($r('app.color.color_text_primary'))
      Text('›')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(22)
        .fontColor(this.themeAccent)
        .width(40)
        .height(40)
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.changeMonth(1);
        })
      Blank()
      Text('今日')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor(this.themeAccent)
        .backgroundColor($r('app.color.color_bg_card'))
        .height(40)
        .padding({ left: 12, right: 12 })
        .textAlign(TextAlign.Center)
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
    .alignItems(VerticalAlign.Center)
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
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .layoutWeight(1)
          .maxLines(1)
        Text(this.agenda.length + ' 项')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .margin({ right: 10 })
        Text('＋ 新建')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeAccent)
          .height(40)
          .padding({ left: 10, right: 10 })
          .textAlign(TextAlign.Center)
          .borderRadius(12)
          .backgroundColor(getThemeAccentSoft())
          .onClick(() => {
            this.newTitle = '';
            this.createHint = '';
            this.showCreate = true;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.missingDueCount > 0) {
        Text('有 ' + this.missingDueCount.toString() + ' 条记录未设置截止时间，暂按创建日展示')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
      }

      if (this.agenda.length === 0) {
        Text('这一天暂无日程')
          .fontFamily(Typography.SANS_FAMILY)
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
              .fontFamily(Typography.SANS_FAMILY)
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
          .constraintSize({ minHeight: 48 })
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

  /** V7 L3 新建日程弹层：只做标题（必填）+ 所选日期 + 固定 09:00 */
  @Builder
  createPanel() {
    Column() {
      Blank()
      Column({ space: 14 }) {
        Row()
          .width(36)
          .height(4)
          .borderRadius(2)
          .backgroundColor($r('app.color.color_skeleton'))
          .margin({ bottom: 2 })

        Text('新建日程')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(17)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
          .width('100%')

        Text('日程标题（必填）')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')

        TextInput({ text: this.newTitle, placeholder: '请输入日程标题' })
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(15)
          .height(46)
          .backgroundColor($r('app.color.color_input_bg'))
          .borderRadius(12)
          .padding({ left: 14, right: 14 })
          .caretColor(getThemeAccent())
          .onChange((value: string) => {
            this.newTitle = value;
            if (value.trim().length > 0) {
              this.createHint = '';
            }
          })

        Column({ space: 10 }) {
          Row() {
            Text('日期')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(13)
              .fontColor($r('app.color.color_text_secondary'))
              .layoutWeight(1)
            Text(this.year + ' 年 ' + this.month + ' 月 ' + this.selectedDay + ' 日')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(14)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
          }
          .width('100%')
          Row() {
            Text('时间')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(13)
              .fontColor($r('app.color.color_text_secondary'))
              .layoutWeight(1)
            Text('09:00（固定）')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(14)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
          }
          .width('100%')
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.color_input_bg'))
        .borderRadius(12)

        if (this.createHint.length > 0) {
          Text(this.createHint)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(12)
            .fontColor($r('app.color.color_danger'))
            .width('100%')
        }

        Text('保存至本机日程；系统日历权限未授予时不影响本地查看，需系统提醒可在详情页授权后开启')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
          .lineHeight(18)

        Row({ space: 12 }) {
          Text('取消')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(14)
            .fontColor($r('app.color.color_text_secondary'))
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .height(46)
            .borderRadius(23)
            .backgroundColor($r('app.color.color_input_bg'))
            .onClick(() => {
              if (!this.isSavingSchedule) {
                this.showCreate = false;
                this.createHint = '';
              }
            })
          Text(this.isSavingSchedule ? '保存中…' : '保存')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(14)
            .fontWeight(Weight.TITLE)
            .fontColor(this.newTitle.trim().length > 0 && !this.isSavingSchedule
              ? Color.White : $r('app.color.color_text_tertiary'))
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .height(46)
            .borderRadius(23)
            .backgroundColor(this.newTitle.trim().length > 0 && !this.isSavingSchedule
              ? this.themeAccent : $r('app.color.color_disabled'))
            .onClick(() => {
              this.createSchedule();
            })
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxWidth: 460 })
      .padding(20)
      .backgroundColor($r('app.color.color_bg_card'))
      .borderRadius({ topLeft: 30, topRight: 30, bottomLeft: 20, bottomRight: 20 })
      .onClick(() => {
        // 吞掉点击，避免穿透到遮罩把弹层关掉
      })
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Center)
    // R23：底部要抬过悬浮 Dock（56 + 24），否则「取消/保存」被胶囊盖住
    .padding({ left: 20, right: 20, bottom: Layout.TAB_BAR_HEIGHT + Layout.TAB_BAR_BOTTOM_MARGIN + 24 })
    .backgroundColor($r('app.color.color_scrim'))
    .onClick(() => {
      if (!this.isSavingSchedule) {
        this.showCreate = false;
      }
    })
  }

  @Builder
  calendarList() {
    List({ space: 12 }) {
      if (!this.embedded) {
        ListItem() {
          Column({ space: 0 }) {
            Row().width('100%').height(Layout.CONTENT_TOP_INSET)
            this.backRow()
          }
          .width('100%')
        }
      }
      ListItem() {
        this.modeToggle()
      }
      if (this.loading) {
        ListItem() {
          Column() {
            LoadingProgress().width(32).height(32).color(this.themeAccent)
          }
          .width('100%')
          .height(220)
          .justifyContent(FlexAlign.Center)
        }
      } else if (this.loadError) {
        ListItem() {
          ErrorState({
            title: '日历加载失败',
            subtitle: '本地日程读取失败，数据没有丢失，请点击重试',
            actionLabel: '重试',
            onRetry: () => { this.reloadData(); }
          })
        }
      } else {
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
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .fadingEdge(false)
    .contentEndOffset((this.embedded ? 168 : Layout.LIST_BOTTOM_CLEARANCE) + this.bottomInset)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      if (this.embedded) {
        // 嵌入 ItemsPage 时不再包一层 Navigation：宿主已有 Navigation，且全屏仅保留这一条 List 滚动体
        this.calendarList()
      } else {
        Navigation(this.navStack) {
          this.calendarList()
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
      }

      if (this.showCreate) {
        this.createPanel()
      }
    }
    .width('100%')
    .height('100%')
  }
}
