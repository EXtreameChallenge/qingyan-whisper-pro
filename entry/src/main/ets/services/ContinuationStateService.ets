/**
 * ContinuationStateService —— 应用接续状态桥接（TASK-COMP-TECH-ENHANCE-001）
 *
 * UIAbility 无法直接读取页面 @Local 状态，页面也无法直接读取 wantParams。
 * 该单例作为唯一状态桥：页面在输入变化时写入草稿，EntryAbility.onContinue()
 * 读出并塞进 wantParam；对端恢复时写回，页面 aboutToAppear 读取。
 *
 * 容量约束：wantParams 总量必须远小于 100KB，这里把草稿限制在 4096 字符。
 * 不参与任何业务判定，仅承载接续所需的 UI 状态。
 */
export class ContinuationStateService {
  private static instance: ContinuationStateService | null = null;

  private draftText: string = '';
  private targetPage: string = '';
  private restored: boolean = false;
  /** 2.2.0：桌面快捷方式/卡片/通知栏按钮拉起首页时，进入首页后自动打开"导入群消息"面板 */
  private openImportRequested: boolean = false;

  private static readonly MAX_DRAFT_LENGTH: number = 4096;

  static getInstance(): ContinuationStateService {
    if (ContinuationStateService.instance === null) {
      ContinuationStateService.instance = new ContinuationStateService();
    }
    return ContinuationStateService.instance;
  }

  setDraftText(value: string): void {
    this.draftText = value.length > ContinuationStateService.MAX_DRAFT_LENGTH
      ? value.substring(0, ContinuationStateService.MAX_DRAFT_LENGTH)
      : value;
  }

  getDraftText(): string {
    return this.draftText;
  }

  setTargetPage(page: string): void {
    this.targetPage = page;
  }

  consumeTargetPage(): string {
    const page = this.targetPage;
    this.targetPage = '';
    return page;
  }

  markRestored(): void {
    this.restored = true;
  }

  isRestored(): boolean {
    return this.restored;
  }

  /** 2.2.0：请求首页自动打开导入面板（快捷方式"记一条消息"/卡片"记一条"/通知按钮） */
  requestOpenImport(): void {
    this.openImportRequested = true;
  }

  /** 一次性消费：有请求返回 true 并清零，避免每次进首页都弹面板 */
  consumeOpenImportRequest(): boolean {
    const flag = this.openImportRequested;
    this.openImportRequested = false;
    return flag;
  }
}
