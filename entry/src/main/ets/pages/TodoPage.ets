import { IntelligenceDao } from '../database/IntelligenceDao';
import { IntelligenceItem } from '../models/IntelligenceItem';
import { router, promptAction, TextModifier } from '@kit.ArkUI';
import { emitter } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { TodoSideEffectService } from '../services/TodoSideEffectService';
import { ErrorState } from '../components/ErrorState';
import { EmptyState } from '../components/EmptyState';
import { Radius, ShadowToken, Typography, Layout, getThemeAccent } from '../constants/DesignTokens';
import { LiveViewService, LiveViewState } from '../services/LiveViewService';
import { subscribeDataChanged, unsubscribeDataChanged } from '../services/DataRefreshBus';

/** 逾期排序辅助：带原始索引的待办项，用于稳定排序 */
interface IndexedTodo {
  item: IntelligenceItem;
  index: number;
}

/**
 * TASK-05-TODO-PRIORITY-IMPLEMENT-001：重要性排序与手动标记
 */
@Entry
@ComponentV2
export struct TodoPage {
  /** R21：作为主 Tab 嵌入时为 true（隐藏返回行与内层标题栏） */
  @Param embedded: boolean = false;
  /**
   * R25 平板分栏：为 true 时点卡片不 router.pushUrl，改为回调 onSelectId 由宿主
   * 在右侧渲染详情（左右同屏，列表不离开视野）。
   */
  @Param wideMode: boolean = false;
  @Param selectedId: number = 0;
  @Param onSelectId: (id: number) => void = (id: number): void => {
  };
  /**
   * R25：系统底部避让（vp）。由 Index 的 @Provider 下发，测量完成后自动刷新——
   * 固定 120vp 在带手势条的设备上不够，末条会被 Dock 压住。
   */
  @Consumer('bottomInset') bottomInset: number = 0;
  @Local todoItems: IntelligenceItem[] = [];
  @Local isLoading: boolean = false;
  @Local hasLoadedOnce: boolean = false;
  @Local hasLoadError: boolean = false;
  @Local filterIndex: number = 0; // 0=全部, 1=未完成, 2=已完成
  @Local filteredItems: IntelligenceItem[] = [];
  @Local sortBy: string = 'time'; // 'time' | 'priority'
  @Local togglingId: number = -1; // per-item 防重入：正在切换完成状态的任务ID
  @Local isListInteracting: boolean = false; // 列表级交互锁
  private lastActionTime: number = 0; // 全局时间戳防抖：最后一次有效操作时间
  // C13（R17-B）：页内编辑面板状态；editId < 0 表示未在编辑
  @Local editId: number = -1;
  @Local editTitle: string = '';
  @Local editDesc: string = '';
  @Local editDue: string = '';
  @Local editPriority: number = 0;
  @Local editSaving: boolean = false;
  // ——— R21-LIVEVIEW 场景二：专注计时（官方 TIMER 场景）———
  // 真机：TimerCapsule + ${placeholder.timer} 由系统渲染；
  // 模拟器/无 AGC 权益：静默降级为本页横幅（衬线大数字倒计时），业务不受影响。
  @Local focusActive: boolean = false;
  @Local focusFallback: boolean = false;
  @Local focusTaskId: number = -1;
  @Local focusTaskTitle: string = '';
  @Local focusRemainMs: number = 0;
  /** 消失呼吸动效进行中（有限两拍，动完即收起；禁止无限动画） */
  @Local focusDismissing: boolean = false;
  @Local focusBreath: number = 1;
  private focusTotalMs: number = TodoPage.FOCUS_DEFAULT_MINUTES * 60 * 1000;
  private focusEndAt: number = 0;
  private focusTickId: number = -1;
  private static readonly FOCUS_DEFAULT_MINUTES: number = 25;
  private static readonly ACTION_DEBOUNCE_MS: number = 600; // 防抖窗口 600ms
  private intelligenceDao: IntelligenceDao = new IntelligenceDao();
  // R17C-PATCH M5：与 Index 一致的 Navigation 外壳 + 标题栏显式衬线体
  private navStack: NavPathStack = new NavPathStack();
  private mainTitleModifier: TextModifier = new TextModifier();
  private subTitleModifier: TextModifier = new TextModifier();

  /**
   * R23：跨页数据变更订阅。详情页「+ 加入待办」/ AI 助理「设为待办」写入新行后，
   * 本页若已挂载不会自动重查（实拍：返回列表还是旧条数）。绑定固定引用便于解绑。
   */
  private onDataChanged: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.refreshData();
  };

  async aboutToAppear(): Promise<void> {
    subscribeDataChanged(this.onDataChanged);
    this.mainTitleModifier.fontFamily(Typography.FAMILY);
    this.mainTitleModifier.fontSize(24);
    this.mainTitleModifier.fontWeight(FontWeight.Bold);
    this.subTitleModifier.fontFamily(Typography.FAMILY);
    this.subTitleModifier.fontSize(12);
    await this.loadTodos();
    this.hasLoadedOnce = true;
  }

  onPageShow(): void {
    if (this.hasLoadedOnce) {
      this.refreshData();
    }
  }

  aboutToDisappear(): void {
    unsubscribeDataChanged(this.onDataChanged);
    // 页面卸载时清掉倒计时 tick；实况窗交给系统生命周期（lifeCycleMode），
    // 这里不强杀，避免与用户在系统胶囊上的操作竞态。
    this.stopFocusTick();
  }

  /** 首次加载或重试时调用，显示 LoadingProgress */
  async loadTodos(): Promise<void> {
    this.isLoading = true;
    this.hasLoadError = false;
    try {
      this.todoItems = await this.intelligenceDao.getTodosSorted(this.sortBy);
      this.applyFilter();
    } catch (error) {
      console.error('Load todos failed: ' + String(error));
      this.hasLoadError = true;
      promptAction.showToast({ message: '待办数据加载失败' });
    }
    this.isLoading = false;
  }

  /** 后台刷新，不显示全屏 Loading，保持页面稳定 */
  async refreshData(): Promise<void> {
    try {
      this.todoItems = await this.intelligenceDao.getTodosSorted(this.sortBy);
      this.applyFilter();
    } catch (error) {
      console.error('Refresh todos failed: ' + String(error));
    }
  }

  applyFilter(): void {
    if (this.filterIndex === 0) {
      this.filteredItems = this.todoItems;
    } else if (this.filterIndex === 1) {
      this.filteredItems = this.todoItems.filter((item: IntelligenceItem): boolean => !item.isCompleted);
    } else {
      this.filteredItems = this.todoItems.filter((item: IntelligenceItem): boolean => item.isCompleted);
    }
    // 逾期任务排在最前面（AC-T05-03-03）
    this.sortOverdueFirst();
  }

  /** 判断是否逾期：未完成 + 有截止时间 + 日期可解析 + 已过截止时间 */
  private isOverdue(item: IntelligenceItem): boolean {
    if (item.isCompleted) {
      return false;
    }
    if (!item.dueTime) {
      return false;
    }
    try {
      const dueDate = new Date(item.dueTime);
      if (isNaN(dueDate.getTime())) {
        return false;
      }
      const now = new Date();
      return dueDate.getTime() < now.getTime();
    } catch (e) {
      return false;
    }
  }

  /** 计算逾期天数：向下取整，不返回负数 */
  private getOverdueDays(item: IntelligenceItem): number {
    if (!this.isOverdue(item)) {
      return 0;
    }
    try {
      const dueDate = new Date(item.dueTime);
      const now = new Date();
      const diffMs = now.getTime() - dueDate.getTime();
      const diffDays = Math.floor(diffMs / (1000 * 60 * 60 * 24));
      return diffDays > 0 ? diffDays : 0;
    } catch (e) {
      return 0;
    }
  }

  /** 二次排序：逾期任务排在最前面，其余保持原排序（AC-T05-03-03）
   *  批准规则：未完成逾期始终排在未逾期之前；逾期组内部遵守当前排序模式；
   *  非逾期组内部同样遵守 D-007；已完成不参与逾期判断。 */
  private sortOverdueFirst(): void {
    // 记录原始索引，确保排序不依赖 sort 稳定性
    const indexed: IndexedTodo[] = this.filteredItems.map(
      (item: IntelligenceItem, index: number): IndexedTodo => {
        const entry: IndexedTodo = { item: item, index: index };
        return entry;
      }
    );
    indexed.sort((a: IndexedTodo, b: IndexedTodo): number => {
      const aOverdue = this.isOverdue(a.item) ? 0 : 1;
      const bOverdue = this.isOverdue(b.item) ? 0 : 1;
      if (aOverdue !== bOverdue) {
        return aOverdue - bOverdue;
      }
      // 同一逾期状态下，保持原始相对顺序（与 SQL 排序结果一致）
      return a.index - b.index;
    });
    this.filteredItems = indexed.map(
      (entry: IndexedTodo): IntelligenceItem => entry.item
    );
  }

  /** 全局防抖检查：返回 true 表示被拦截 */
  private isDebounced(): boolean {
    const now: number = Date.now();
    if (now - this.lastActionTime < TodoPage.ACTION_DEBOUNCE_MS) {
      return true;
    }
    this.lastActionTime = now;
    return false;
  }

  async toggleComplete(item: IntelligenceItem): Promise<void> {
    // 全局时间戳防抖
    if (this.isDebounced()) {
      return;
    }
    // 列表级锁
    if (this.isListInteracting) {
      return;
    }
    // per-item 锁
    if (this.togglingId === item.id) {
      return;
    }

    this.isListInteracting = true;
    this.togglingId = item.id;
    // W5-FIX③：先在本地把目标状态翻转（@Trace 观察属性，卡片勾选态即时重渲染），
    // 再落库并重查对账；避免「勾选后需重启才显示完成」的延迟刷新问题。
    const target: boolean = !item.isCompleted;
    item.isCompleted = target;
    try {
      if (target) {
        await this.intelligenceDao.markAsCompleted(item.id);
        // 2.3.0 收口（R8）：完成待办后取消已发布的代理提醒并移出系统日历（失败不阻断主链路）
        await TodoSideEffectService.getInstance().clearTodoSideEffects(
          getContext(this) as common.Context, item.id);
      } else {
        await this.intelligenceDao.markAsUncompleted(item.id);
      }
      await this.refreshData();
    } catch (error) {
      // 落库失败：回滚本地乐观翻转，保持界面与数据库一致
      item.isCompleted = !target;
      console.error('Toggle complete failed: ' + String(error));
      promptAction.showToast({ message: '操作失败，请重试' });
    } finally {
      this.togglingId = -1;
      this.isListInteracting = false;
    }
  }

  async togglePriority(item: IntelligenceItem): Promise<void> {
    // 全局时间戳防抖：重要性操作也受保护
    if (this.isDebounced()) {
      return;
    }
    // 列表级锁
    if (this.isListInteracting) {
      return;
    }

    this.isListInteracting = true;
    try {
      const newPriority = item.priority === 1 ? 0 : 1;
      await this.intelligenceDao.setPriority(item.id, newPriority);
      await this.refreshData();
    } catch (error) {
      console.error('Toggle priority failed: ' + String(error));
      promptAction.showToast({ message: '操作失败，请重试' });
    } finally {
      this.isListInteracting = false;
    }
  }

  switchSortMode(): void {
    this.sortBy = this.sortBy === 'time' ? 'priority' : 'time';
    this.refreshData();
  }

  formatDueTime(dueTime: string): string {
    if (!dueTime) {
      return '无期限';
    }
    try {
      const date = new Date(dueTime);
      if (isNaN(date.getTime())) {
        return dueTime;
      }
      const month = date.getMonth() + 1;
      const day = date.getDate();
      const hours = String(date.getHours()).padStart(2, '0');
      const minutes = String(date.getMinutes()).padStart(2, '0');
      return `${month}月${day}日 ${hours}:${minutes}`;
    } catch (e) {
      return dueTime;
    }
  }

  getActionText(item: IntelligenceItem): string {
    if (item.actionItem && item.actionItem.length > 0) {
      return item.actionItem;
    }
    return item.summary;
  }

  /** R27：卡面标题极度精简——限 15 字，超出截断加省略号。降级链：actionItem → summary */
  getCardTitle(item: IntelligenceItem): string {
    let raw: string = '';
    if (item.actionItem && item.actionItem.length > 0) {
      raw = item.actionItem;
    } else if (item.summary && item.summary.length > 0) {
      raw = item.summary;
    }
    raw = raw.trim();
    if (raw.length === 0) {
      return '（无标题）';
    }
    return raw.length > 15 ? raw.substring(0, 15) + '…' : raw;
  }

  /**
   * R25：打开详情。
   * 手机窄屏 → 二级路由页（只传 id，详情页自行查库，避免一长串路由参数与库内容两份真相）；
   * 平板分栏 → 回调宿主选中，右侧同屏渲染。
   */
  private openDetail(item: IntelligenceItem): void {
    if (this.wideMode) {
      this.onSelectId(item.id);
      return;
    }
    router.pushUrl({
      url: 'pages/TodoDetail',
      params: {
        id: item.id,
        // R23：子待办需要挂到同一条通知下（intelligence_item.notification_id）
        notificationId: item.notificationId
      }
    }).catch((error: Error) => {
      console.error('Open todo detail failed: ' + String(error));
      promptAction.showToast({ message: '打开详情失败，请重试' });
    });
  }

  // ---------------- C13：编辑 ----------------
  private openEdit(item: IntelligenceItem): void {
    this.editId = item.id;
    this.editTitle = this.getActionText(item);
    this.editDesc = item.summary ?? '';
    this.editDue = item.dueTime ?? '';
    this.editPriority = item.priority;
  }

  private cancelEdit(): void {
    this.editId = -1;
    this.editTitle = '';
    this.editDesc = '';
    this.editDue = '';
    this.editPriority = 0;
  }

  // ---------------- R21-LIVEVIEW 场景二：专注计时 ----------------

  /** 长按快捷菜单：开始专注（番茄钟 25 分钟）/ 编辑 / 取消 */
  private openLongPressMenu(item: IntelligenceItem): void {
    const label: string = this.getActionText(item);
    promptAction.showDialog({
      title: '快捷操作',
      message: label.length > 40 ? label.substring(0, 40) + '…' : label,
      buttons: [
        { text: '开始专注 25 分钟', color: getThemeAccent() },
        { text: '编辑', color: $r('app.color.color_text_secondary') },
        { text: '取消', color: $r('app.color.color_text_tertiary') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 0) {
        this.startFocus(item);
      } else if (result.index === 1) {
        this.openEdit(item);
      }
    }).catch((error: Error) => {
      console.error('Long-press menu failed: ' + String(error));
    });
  }

  /**
   * 开始专注。真机走实况窗（TimerCapsule 倒计时 + 卡片「标记完成」快捷按钮）；
   * 模拟器/无权益静默降级为页内横幅，倒计时与落库逻辑完全一致。
   */
  private async startFocus(item: IntelligenceItem): Promise<void> {
    if (this.focusActive) {
      promptAction.showToast({ message: '已有专注进行中，请先结束' });
      return;
    }
    const minutes: number = TodoPage.FOCUS_DEFAULT_MINUTES;
    const title: string = this.getActionText(item);
    this.focusTotalMs = minutes * 60 * 1000;
    this.focusEndAt = Date.now() + this.focusTotalMs;
    this.focusTaskId = item.id;
    this.focusTaskTitle = title;
    this.focusRemainMs = this.focusTotalMs;
    this.focusActive = true;
    this.focusDismissing = false;
    this.focusBreath = 1;
    const started: LiveViewState = await LiveViewService.getInstance()
      .startFocus(title, minutes, item.id);
    this.focusFallback = started.mode === 'fallback';
    this.startFocusTick();
    promptAction.showToast({
      message: this.focusFallback ? '已开始专注（页内计时 · 实况窗不可用）' : '已开始专注，状态栏胶囊可看倒计时'
    });
  }

  private startFocusTick(): void {
    this.stopFocusTick();
    this.focusTickId = setInterval(() => {
      const remain: number = this.focusEndAt - Date.now();
      if (remain <= 0) {
        this.focusRemainMs = 0;
        this.finishFocus(false, true);
      } else {
        this.focusRemainMs = remain;
      }
    }, 1000);
  }

  private stopFocusTick(): void {
    if (this.focusTickId >= 0) {
      clearInterval(this.focusTickId);
      this.focusTickId = -1;
    }
  }

  /**
   * 结束专注。
   * @param completed true = 「标记完成」（顺带把任务落库为已完成）
   * @param timedOut  true = 倒计时自然结束（播报文案不同）
   */
  private async finishFocus(completed: boolean, timedOut: boolean = false): Promise<void> {
    if (!this.focusActive || this.focusDismissing) {
      return;
    }
    this.stopFocusTick();
    await LiveViewService.getInstance().stopFocus();
    if (completed && this.focusTaskId >= 0) {
      try {
        await this.intelligenceDao.markAsCompleted(this.focusTaskId);
        await TodoSideEffectService.getInstance().clearTodoSideEffects(
          getContext(this) as common.Context, this.focusTaskId);
        this.refreshData();
        promptAction.showToast({ message: '已标记完成' });
      } catch (error) {
        console.error('Focus mark complete failed: ' + String(error));
        promptAction.showToast({ message: '标记完成失败，请重试' });
      }
    } else if (timedOut) {
      promptAction.showToast({ message: '专注完成，休息一下吧' });
    }
    // 呼吸两拍后收起（有限次动画 + 显式复位；禁止无限呼吸）
    this.focusDismissing = true;
    this.focusBreath = 0.86;
    animateTo({ duration: 700, curve: Curve.EaseInOut, iterations: 2, playMode: PlayMode.Alternate }, () => {
      this.focusBreath = 1;
    });
    setTimeout(() => {
      this.focusActive = false;
      this.focusDismissing = false;
      this.focusBreath = 1;
      this.focusTaskId = -1;
      this.focusTaskTitle = '';
      this.focusRemainMs = 0;
      this.focusFallback = false;
    }, 1500);
  }

  /** 倒计时显示：衬线大数字（真机胶囊由系统渲染数字；此格式用于页内降级横幅） */
  private formatFocusRemain(): string {
    const totalSec: number = Math.max(0, Math.ceil(this.focusRemainMs / 1000));
    const m: number = Math.floor(totalSec / 60);
    const s: number = totalSec % 60;
    // R22-FINAL：去掉 ⏳ emoji 前缀（是「横幅告示牌」观感的主因），图标改由
    // buildFocusBanner 里的小号 SymbolGlyph 承担
    return (m < 10 ? '0' + m : String(m)) + ':' + (s < 10 ? '0' + s : String(s));
  }

  /** 专注横幅：真机=实况窗的页内镜像状态；降级=唯一倒计时 UI。
   *  R22-FINAL：圆角统一 28vp（Radius.CARD）、左右 20vp 版心（随 List 对齐列表卡），
   *  倒计时数字改衬线 900 + letterSpacing(-1) 与 Bento 大数字同风格，字号 28→24 收敛。 */
  @Builder
  buildFocusBanner() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.clock_fill'))
            .fontSize(15)
            .fontColor([getThemeAccent()])
          Text(this.formatFocusRemain())
            .fontFamily(Typography.FAMILY)
            .fontSize(24)
            .fontWeight(900)
            .letterSpacing(-1)
            .fontColor(getThemeAccent())
        }
        .alignItems(VerticalAlign.Center)

        Text(this.focusTaskTitle)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.focusFallback) {
          Text('实况窗不可用 · 页内计时中')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('标记完成')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .backgroundColor(getThemeAccent())
        .borderRadius(16)
        .onClick(() => {
          this.finishFocus(true);
        })

      Text('结束')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor($r('app.color.color_text_secondary'))
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .backgroundColor($r('app.color.color_bg_page'))
        .borderRadius(16)
        .onClick(() => {
          this.finishFocus(false);
        })
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .scale({ x: this.focusBreath, y: this.focusBreath })
  }

  /** 归一化截止时间输入：空串保留为空；非法返回 'INVALID'；合法统一为 YYYY-MM-DDTHH:mm:00 */
  private normalizeDue(input: string): string {
    const t: string = input.trim();
    if (t.length === 0) {
      return '';
    }
    const parsed: Date = new Date(t.replace(' ', 'T'));
    if (isNaN(parsed.getTime())) {
      return 'INVALID';
    }
    const pad = (n: number): string => n < 10 ? '0' + n : String(n);
    return String(parsed.getFullYear()) + '-' + pad(parsed.getMonth() + 1) + '-' + pad(parsed.getDate()) +
      'T' + pad(parsed.getHours()) + ':' + pad(parsed.getMinutes()) + ':00';
  }

  private async saveEdit(): Promise<void> {
    if (this.editSaving) {
      return;
    }
    const title: string = this.editTitle.trim();
    if (title.length === 0) {
      promptAction.showToast({ message: '标题不能为空' });
      return;
    }
    const due: string = this.normalizeDue(this.editDue);
    if (due === 'INVALID') {
      promptAction.showToast({ message: '截止时间格式不正确，示例：2026-11-15 17:00' });
      return;
    }
    this.editSaving = true;
    try {
      await this.intelligenceDao.updateTodoFields(this.editId, title, this.editDesc.trim(), due, this.editPriority);
      promptAction.showToast({ message: '已保存' });
      this.cancelEdit();
      await this.refreshData();
    } catch (error) {
      console.error('Save todo failed: ' + String(error));
      promptAction.showToast({ message: '保存失败，请重试' });
    } finally {
      this.editSaving = false;
    }
  }

  // ---------------- C15：单条删除 ----------------
  private confirmDelete(item: IntelligenceItem): void {
    const label: string = this.getActionText(item);
    this.getUIContext().showAlertDialog({
      title: '删除待办',
      message: '确定删除「' + (label.length > 20 ? label.substring(0, 20) + '…' : label) + '」？此操作不可撤销。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.color_overdue'),
        action: () => {
          this.doDelete(item.id);
        }
      }
    });
  }

  private async doDelete(id: number): Promise<void> {
    try {
      await this.intelligenceDao.deleteById(id);
      // 2.3.0 收口（R8）：删除待办后取消已发布的代理提醒并移出系统日历
      await TodoSideEffectService.getInstance().clearTodoSideEffects(getContext(this) as common.Context, id);
      if (this.editId === id) {
        this.cancelEdit();
      }
      promptAction.showToast({ message: '已删除' });
      await this.refreshData();
    } catch (error) {
      console.error('Delete todo failed: ' + String(error));
      promptAction.showToast({ message: '删除失败，请重试' });
    }
  }

  @Builder
  buildEditPanel() {
    Column({ space: 10 }) {
      Text('编辑待办')
        .fontFamily(Typography.FAMILY)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.color_text_primary'))
        .width('100%')

      TextInput({ text: this.editTitle, placeholder: '标题（不能为空）' })
        .fontSize(14)
        .backgroundColor($r('app.color.color_bg_page'))
        .borderRadius(8)
        .caretColor(getThemeAccent())
        .onChange((value: string) => {
          this.editTitle = value;
        })

      TextInput({ text: this.editDesc, placeholder: '内容/描述' })
        .fontSize(14)
        .backgroundColor($r('app.color.color_bg_page'))
        .borderRadius(8)
        .caretColor(getThemeAccent())
        .onChange((value: string) => {
          this.editDesc = value;
        })

      TextInput({ text: this.editDue, placeholder: '截止时间 2026-11-15 17:00（留空表示无期限）' })
        .fontSize(14)
        .backgroundColor($r('app.color.color_bg_page'))
        .borderRadius(8)
        .caretColor(getThemeAccent())
        .onChange((value: string) => {
          this.editDue = value;
        })

      Row({ space: 8 }) {
        Text('优先级')
          .fontFamily(Typography.FAMILY)
          .fontSize(13)
          .fontColor($r('app.color.color_text_secondary'))
        Text(this.editPriority === 1 ? '重要' : '普通')
          .fontFamily(Typography.FAMILY)
          .fontSize(13)
          .fontColor(this.editPriority === 1 ? $r('app.color.color_due_soon') : $r('app.color.color_text_secondary'))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .backgroundColor($r('app.color.color_bg_page'))
          .borderRadius(12)
          .onClick(() => {
            this.editPriority = this.editPriority === 1 ? 0 : 1;
          })
        Blank()
      }
      .width('100%')

      Row({ space: 10 }) {
        Button('取消')
          .fontSize(14)
          .fontColor($r('app.color.color_text_secondary'))
          .backgroundColor($r('app.color.color_bg_page'))
          .borderRadius(18)
          .layoutWeight(1)
          .onClick(() => {
            this.cancelEdit();
          })
        Button(this.editSaving ? '保存中…' : '保存')
          .fontSize(14)
          .fontColor(Color.White)
          .backgroundColor(getThemeAccent())
          .borderRadius(18)
          .layoutWeight(1)
          .enabled(!this.editSaving)
          .onClick(() => {
            this.saveEdit();
          })
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .margin({ bottom: 12 })
  }

  /**
   * R22-FINAL v2：顶部「列表 | 日历」切换 Tab（任务书第一优先级口径）。
   * 列表=当前页（选中态）；日历=进入日历视图（CalendarPage，月/日视图+彩色圆点+左右滑动）。
   * 口径偏差：日历为独立路由页而非页内 if 切换——避免把第二个 Navigation+Scroll
   * 塞进本页触发嵌套滚动铁律；交互结果等价（点日历即见日历，返回回列表）。
   * R23：嵌入 ItemsPage 时本 Tab 整体不再渲染——「列表 | 日历」由 ItemsPage 顶栏
   * 的视图切换接管（页内互斥挂载 TodoPage/CalendarPage，无路由跳转）。
   */
  @Builder
  buildViewModeTab() {
    Row({ space: 0 }) {
      Text('列表')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .backgroundColor(getThemeAccent())
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .borderRadius(14)
      Text('日历')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.color_text_secondary'))
        .backgroundColor(Color.Transparent)
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .onClick(() => {
          router.pushUrl({ url: 'pages/CalendarPage' });
        })
    }
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(16)
    .clip(true)
  }

  build() {
    Navigation(this.navStack) {
      // R21-STEP1：单一纵向 List。
      // 旧实现是 Column（返回行 + 筛选行 + 编辑面板 + 内层 List），外层不滚动、内层独立滚动，
      // 编辑面板一展开可视区就被压缩，待办列表只剩很窄一条 —— 即"局部滚动"观感。
      // 现在返回行 / 筛选行 / 编辑面板 / 任务卡全部同属一个 List，只有一处滚动体。
      List({ space: 12 }) {
        ListItem() {
          Column({ space: 0 }) {
            // 让位语义（R23 修订）：
            //   独立路由页：必须让位，否则返回行钻到半透明标题栏底下。
            //   嵌入 ItemsPage：宿主顶部已让位并带分段头，本页跳过，避免双重留白。
            //   （旧注释「嵌入 Tab 也必须让」针对的是直接嵌 Index Stack 的旧结构，
            //   ItemsPage 结构下该前提已不成立。）
            if (!this.embedded) {
              Row().width('100%').height(Layout.CONTENT_TOP_GAP)
              Row({ space: 8 }) {
                Row({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.chevron_left'))
                    .fontSize(20)
                    .fontColor([getThemeAccent()])
                  Text('返回')
                    .fontFamily(Typography.FAMILY)
                    .fontSize(14)
                    .fontColor(getThemeAccent())
                }
                .onClick(() => {
                  router.back();
                })
                Blank()
                this.buildViewModeTab()
              }
              .width('100%')
              .padding({ left: 4, right: 4, top: 8, bottom: 12 })
              .alignItems(VerticalAlign.Center)
            }
            // R23：嵌入模式下「列表 | 日历」由 ItemsPage 顶栏接管，此处不再渲染，
            // 避免与宿主视图切换重复。
          }
          .width('100%')
        }

        // 过滤标签 + 排序切换
        // R22-FINAL v2：「日历」入口升级为顶部「列表 | 日历」切换 Tab（buildViewModeTab），
        // 本行移除独立日历 chip，顺带消除筛选行宽度溢出隐患。
        ListItem() {
          Row({ space: this.wideMode ? 6 : 12 }) {
            this.buildFilterTab('全部', 0)
            this.buildFilterTab('未完成', 1)
            this.buildFilterTab('已完成', 2)

            Blank()

            Row({ space: 4 }) {
              Text(this.sortBy === 'time' ? '按时间' : '按重要性')
                .fontFamily(Typography.FAMILY)
                .fontSize(13)
                .fontColor($r('app.color.color_text_secondary'))
            }
            .padding({
              left: this.wideMode ? 8 : 12, right: this.wideMode ? 8 : 12,
              top: 6, bottom: 6
            })
            .backgroundColor($r('app.color.color_bg_card'))
            .borderRadius(16)
            .onClick(() => {
              this.switchSortMode();
            })
          }
          .width('100%')
          .padding({ bottom: 16 })
        }

        // C13：编辑面板（editId >= 0 时显示）
        if (this.editId >= 0) {
          ListItem() {
            this.buildEditPanel()
          }
        }

        // R21-LIVEVIEW 场景二：专注横幅（进行中恒显示；收起走呼吸动效）
        if (this.focusActive) {
          ListItem() {
            this.buildFocusBanner()
          }
        }

        if (this.isLoading) {
          ListItem() {
            Column({ space: 12 }) {
              LoadingProgress()
                .width(40)
                .height(40)
                .color(getThemeAccent())
            }
            .width('100%')
            .height(240)
            .justifyContent(FlexAlign.Center)
          }
        } else if (this.hasLoadError) {
          ListItem() {
            ErrorState({
              title: '加载失败',
              subtitle: '待办数据加载失败，请检查后重试',
              actionLabel: '重试',
              onRetry: () => { this.loadTodos(); }
            })
          }
        } else if (this.filteredItems.length === 0) {
          ListItem() {
            EmptyState({
              icon: $r('sys.symbol.doc_text'),
              title: '暂无待办',
              subtitle: '群聊中的待办事项会自动出现在这里'
            })
          }
        } else {
          ForEach(this.filteredItems, (item: IntelligenceItem) => {
            ListItem() {
              this.buildTodoCard(item)
            }
            // R21-REV：卡片间距统一 16vp（任务书 Step 3 口径）
            .margin({ bottom: 16 })
            // TASK-CORE-LIVEVIEW-SCENE-001：任务书「长按或左滑 → 开始专注」的滑动侧入口
            .swipeAction({
              end: {
                builder: () => {
                  this.buildSwipeActions(item)
                }
              }
            })
          }, (item: IntelligenceItem): string => {
            // 复合 key：id + isCompleted + priority + 可编辑内容。
            // C13：buildTodoCard 接收的是普通参数（非 @Param，不具备响应性），
            // 若 key 不含标题/截止时间，编辑保存后节点会被复用而显示旧值，故将内容并入 key 强制重建。
            return item.id.toString() + '_' + item.isCompleted.toString() + '_' + item.priority.toString()
              + '_' + (item.dueTime ?? '') + '_' + this.getActionText(item);
          })
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: this.wideMode ? 12 : 20, right: this.wideMode ? 12 : 20 })
      .scrollBar(BarState.Off)
      // R21-BUGFIX：空态下关掉弹性回弹，避免内容不足一屏时整页上下弹
      .edgeEffect(this.filteredItems.length === 0 ? EdgeEffect.None : EdgeEffect.Spring)
      .fadingEdge(false)
      // R25：基线 120vp + 真实系统避让高度（此前固定 120 在带手势条设备上会被 Dock 压住）
      .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
      .backgroundColor($r('app.color.color_bg_page'))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .title({ main: '待办', sub: '' }, {
      barStyle: BarStyle.STACK,
      mainTitleModifier: this.mainTitleModifier,
      subTitleModifier: this.subTitleModifier
    })
    .titleMode(NavigationTitleMode.Mini)
    // 作为主 Tab 嵌入时，标题由 Index 外层 Navigation 统一承载，避免双层标题栏
    .hideTitleBar(this.embedded)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
  }

  @Builder
  buildFilterTab(label: string, index: number) {
    Text(label)
      .fontFamily(Typography.FAMILY)
      .fontSize(14)
      .fontWeight(this.filterIndex === index ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.filterIndex === index ? Color.White : $r('app.color.color_text_secondary'))
      .padding({
        left: this.wideMode ? 10 : 16, right: this.wideMode ? 10 : 16,
        top: 8, bottom: 8
      })
      .backgroundColor(this.filterIndex === index ? getThemeAccent() : $r('app.color.color_bg_card'))
      .borderRadius(Radius.CARD)
      .onClick(() => {
        this.filterIndex = index;
        this.applyFilter();
      })
  }

  @Builder
  metaTag(text: string) {
    Text(text)
      .fontFamily(Typography.FAMILY)
      .fontSize(11)
      .fontColor($r('app.color.color_text_secondary'))
      .backgroundColor($r('app.color.color_bg_page'))
      .borderRadius(4)
      .padding({ left: 5, right: 5, top: 1, bottom: 1 })
      .margin({ right: 6, bottom: 4 })
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .constraintSize({ maxWidth: 90 })
  }

  @Builder
  buildTodoCard(item: IntelligenceItem) {
    Row({ space: 12 }) {
      // R30-BUGFIX：选中指示条改用左边框（borderWidth left），
      // 彻底避开 height('100%') 在 Row 内的循环高度依赖（撑满全屏 Bug）。
      // 重要性星标（左侧）
      SymbolGlyph(item.priority === 1 ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
        .accessibilityText(item.priority === 1 ? '取消重要标记' : '标记为重要')
        .fontSize(18)
        .fontColor([item.priority === 1 ? $r('app.color.color_due_soon') : $r('app.color.color_text_tertiary')])
        .onClick(() => {
          this.togglePriority(item);
        })

      // R27 内容区：极简——一行标题 + 标签行，长文/来源只在详情页展示
      Column({ space: 5 }) {
        Row({ space: 4 }) {
          Text(this.getCardTitle(item))
            .fontFamily(Typography.FAMILY)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.isOverdue(item)
              ? $r('app.color.color_overdue')
              : (item.isCompleted ? $r('app.color.color_text_tertiary') : $r('app.color.color_text_primary')))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .decoration({ type: item.isCompleted ? TextDecorationType.LineThrough : TextDecorationType.None })
            .layoutWeight(1)

          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(14)
            .fontColor([$r('app.color.color_text_tertiary')])
            .margin({ top: 2 })
        }
        .width('100%')

        // 2.3.6：元信息改 Flex 自动换行 + 删除按钮独立靠右。
        // 旧版单行 Row 放「日期+地点+人名+逾期+删除」，窄屏（单屏手机）必溢出裁切且与勾选圈重叠。
        Row({ space: 4 }) {
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            if (item.dueTime && item.dueTime.length > 0) {
              this.metaTag(this.formatDueTime(item.dueTime))
            }
            if (item.location && item.location.length > 0) {
              this.metaTag(item.location)
            }
            if (item.person && item.person.length > 0) {
              this.metaTag(item.person)
            }
            if (this.isOverdue(item)) {
              Text('逾期' + this.getOverdueDays(item) + '天')
                .fontFamily(Typography.FAMILY)
                .fontSize(11)
                .fontColor($r('app.color.color_overdue'))
                .backgroundColor($r('app.color.color_overdue_bg'))
                .borderRadius(4)
                .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                .margin({ right: 6, bottom: 4 })
            }
          }
          .layoutWeight(1)

          Text('删除')
            .fontFamily(Typography.FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_overdue'))
            .padding({ left: 4, right: 4, top: 1, bottom: 1 })
            .onClick(() => {
              this.confirmDelete(item);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // R21-REV：44×44 圆形勾选按钮。任务书原文反馈「太小太灰」——
      // 上一版视觉圆 26vp / 描边 1.5vp / 颜色 #E2E7DF（在白卡上几乎看不见）。
      // 现改为：视觉圆 32vp、描边 2vp、未完成态用主题青半透明环（#8C4ECDC4），
      // 命中区仍 44vp，完成态实心青底 + 白勾。
      Stack({ alignContent: Alignment.Center }) {
        if (item.isCompleted) {
          Circle()
            .width(32)
            .height(32)
            .fill(getThemeAccent())
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(18)
            .fontColor([Color.White])
        } else {
          // 2.3.6：描边/完成态改跟当前主题 accent，不再写死紫色资源（8 套主题下青/橙/粉/靛都能对上）
          Circle()
            .width(32)
            .height(32)
            .fill(Color.Transparent)
            .stroke(getThemeAccent())
            .strokeWidth(2)
            .opacity(0.65)
        }
      }
      .width(44)
      .height(44)
      .borderRadius(22)
      .transition(TransitionEffect.scale({ x: 0.6, y: 0.6 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 180, curve: Curve.Friction }))
      .accessibilityText(item.isCompleted ? '标记为未完成' : '标记为已完成')
      .onClick(() => {
        this.toggleComplete(item);
      })
    }
    .width('100%')
    .padding(20)
    .borderRadius(Radius.CARD)
    // R30：选中态左边框指示条（替代 height('100%') 指示条）
    .borderWidth({ left: (this.wideMode && this.selectedId === item.id) ? 3 : 0 })
    .borderColor({ left: (this.wideMode && this.selectedId === item.id) ? getThemeAccent() : Color.Transparent })
    .backgroundColor(this.wideMode && this.selectedId === item.id
      ? $r('app.color.color_surface_glass')
      : $r('app.color.color_bg_card'))
    .shadow(ShadowToken.hearthCard)
    // R25：整卡可点 → 详情。子节点（星标/勾选/删除）自带 onClick，
    // ArkUI 的点击命中取最内层，故不会与整卡跳转冲突。
    .onClick(() => {
      this.openDetail(item);
    })
    // R21-STEP3：长按卡片呼出快捷菜单（R21-LIVEVIEW 新增「开始专注」，保留编辑入口）
    .gesture(
      LongPressGesture({ repeat: false, duration: 500 })
        .onAction(() => {
          this.openLongPressMenu(item);
        })
    )
  }

  /**
   * 左滑动作区：「开始专注 / 编辑」。
   * 任务书口径：「长按或左滑某个带时间的任务，点击『开始专注』」——
   * 左滑是本轮新增交互，也是长按之外的可发现入口。
   * R22-FINAL 质感重构：弃用直角撑满背景，改为 16vp 圆角 + 88% 高度内缩的
   * 胶囊按钮（与主卡片呼吸感一致）；最右按钮留 16vp 不贴屏幕边缘；
   * 开始专注 = 品牌绿 + play_fill 图标 + 白字，编辑 = 浅灰底 + 深灰字。
   */
  @Builder
  buildSwipeActions(item: IntelligenceItem) {
    Row({ space: 8 }) {
      // 开始专注：品牌绿胶囊 + 小图标
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.play_fill'))
          .fontSize(15)
          .fontColor([Color.White])
        Text('开始专注')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
      }
      .padding({ left: 16, right: 16 })
      .height('88%')
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(getThemeAccent())
      .borderRadius(16)
      .onClick(() => {
        this.startFocus(item);
      })

      // 编辑：中性灰胶囊（浅色 #F0F0F0 / 深色自动反转）
      Text('编辑')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.color_text_secondary'))
        .padding({ left: 16, right: 16 })
        .height('88%')
        .textAlign(TextAlign.Center)
        .backgroundColor($r('app.color.color_swipe_neutral_bg'))
        .borderRadius(16)
        .margin({ right: 16 })
        .onClick(() => {
          this.openEdit(item);
        })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }
}
