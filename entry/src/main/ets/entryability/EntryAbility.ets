import { AbilityConstant, UIAbility, Want, errorManager, ConfigurationConstant, Configuration } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { systemShare } from '@kit.ShareKit';
import { notificationManager } from '@kit.NotificationKit';
import { DatabaseHelper } from '../database/DatabaseHelper';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { AIExtractService } from '../ai/AIExtractService';
import { SettingsService } from '../utils/SettingsService';
import { CrashLogger } from '../utils/CrashLogger';
import { ContinuationStateService } from '../services/ContinuationStateService';
import { OnDeviceNlpService } from '../services/OnDeviceNlpService';
import { NotificationListenerService } from '../services/NotificationListenerService';
import { AppLockService, AppLockDecision } from '../services/AppLockService';
import { AccountService } from '../services/AccountService';
import { LiveViewService } from '../services/LiveViewService';
import { notifyColorModeChanged } from '../services/ThemeService';
import { splitMessages, SplitMessage } from '../utils/MessageSplitter';

/**
 * ENG-006：初始化结果聚合。onWindowStageCreate 据此判断"首启状态是否可信"，
 * 绝不允许把 Preferences 初始化失败误判为首次启动。
 */
export interface AppInitResult {
  crashLoggerOk: boolean;
  dbOk: boolean;
  settingsOk: boolean;
  settingsInitialized: boolean;
}

const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  // ENG-006：初始化共享 Promise（onCreate 点火、onWindowStageCreate 等待）。
  private appInitPromise: Promise<AppInitResult> | null = null;

  // TASK-04：系统分享接收——暂存原始 Want（冷启动时数据库未就绪，暂存 Want 而非解析后文本）
  // TASK-COMP-TECH-ENHANCE-001：接续 / 卡片跳转所需的应用级状态
  private windowStageRef: window.WindowStage | null = null;
  private pendingTargetPage: string = '';

  private pendingShareWants: Want[] = [];
  // TASK-04：分享消费锁，防止多次 onNewWant 或冷启动消费重叠启动消费者
  private shareProcessing: boolean = false;
  // TASK-04：分享处理专用 listener（懒加载，确保 DatabaseHelper 已初始化后再创建）
  private shareListener: NotificationListenerService | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'Ability onCreate');

    // 全局异常捕获：落盘到 CrashLogger，而不是只打日志
    const observer: errorManager.ErrorObserver = {
      onUnhandledException(errorMsg: string): void {
        hilog.error(DOMAIN, TAG, 'Unhandled exception: %{public}s', errorMsg);
        CrashLogger.getInstance()
          .logCrash('UnhandledException', errorMsg, errorMsg)
          .catch((e: Error): void => {
            hilog.error(DOMAIN, TAG, 'Failed to persist crash: %{public}s', e.message);
          });
      }
    };
    try {
      errorManager.on('error', observer);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Register error observer failed: %{public}s', String(error));
    }

    // ENG-006：启动初始化任务并保存为实例成员 Promise。
    // onCreate 是同步生命周期回调，系统不会 await；此处仅"点火"，
    // 真正的 await 发生在 onWindowStageCreate 中，确保读取 isFirstLaunch 前
    // DatabaseHelper 与 SettingsService 必然已完成初始化，从而消除竞态。
    this.appInitPromise = this.initializeApp();

    // TASK-04：冷启动分享——只同步判断并暂存原始 Want，不启动异步解析。
    // 解析和入库统一在 drainShareQueue() 中、appInitPromise 完成后执行。
    if (this.isShareWant(want)) {
      this.pendingShareWants.push(want);
      hilog.info(DOMAIN, TAG, 'Cold-start share want queued, waiting for init');
    }

    // 接续恢复 / 卡片 targetPage 跳转（两种入口共用同一套恢复逻辑）
    this.restoreContinuation(want, launchParam);
    // R21-LIVEVIEW：实况窗「标记完成」回调（冷启动路径）
    this.handleLiveViewAction(want);
  }

  /**
   * TASK-COMP-TECH-ENHANCE-001：源端准备迁移。
   * 把首页导入框草稿与目标页面写入 wantParam，总量远小于 100KB。
   */
  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    try {
      const state = ContinuationStateService.getInstance();
      const draft: string = state.getDraftText();
      wantParam['draftText'] = draft;
      wantParam['targetPage'] = 'pages/Index';
      wantParam['continueTimestamp'] = String(Date.now());
      hilog.info(DOMAIN, TAG, 'onContinue saved draft, length=%{public}d', draft.length);
      return AbilityConstant.OnContinueResult.AGREE;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'onContinue failed: %{public}s', String(error));
      return AbilityConstant.OnContinueResult.REJECT;
    }
  }

  /**
   * R21-LIVEVIEW：实况窗卡片「标记完成」快捷按钮的回调消费。
   * 机制：ServiceButton.clickAction = WantAgent（不是 postCardAction）→
   * 点击拉起本 Ability 并携带 parameters（liveViewAction=completeTask & taskId）→
   * 冷启动 onCreate / 热启动 onNewWant 都会进到这里。
   * 内部等待 appInitPromise 保证数据库就绪；失败只记录不崩溃（模拟器无实况窗时此路不触发）。
   */
  private handleLiveViewAction(want: Want): void {
    const params: Record<string, Object> | undefined = want.parameters;
    if (!params) {
      return;
    }
    const action: Object | undefined = params['liveViewAction'];
    if (typeof action !== 'string' || action !== 'completeTask') {
      return;
    }
    const taskIdRaw: Object | undefined = params['taskId'];
    if (typeof taskIdRaw !== 'string') {
      hilog.warn(DOMAIN, TAG, 'LiveView action dropped: missing taskId');
      return;
    }
    const taskId: number = Number(taskIdRaw);
    hilog.info(DOMAIN, TAG, 'LiveView completeTask want received, taskId=%{public}s', taskIdRaw);
    if (!this.appInitPromise || isNaN(taskId) || taskId <= 0) {
      hilog.warn(DOMAIN, TAG, 'LiveView action dropped: init missing or bad taskId');
      return;
    }
    this.appInitPromise.then(async (initResult: AppInitResult): Promise<void> => {
      if (!initResult.dbOk) {
        hilog.error(DOMAIN, TAG, 'LiveView action dropped: db not ready');
        return;
      }
      try {
        const dao: IntelligenceDao = new IntelligenceDao();
        await dao.markAsCompleted(taskId);
        // 同步收掉实况窗（胶囊+卡片）
        await LiveViewService.getInstance().stopFocus();
        hilog.info(DOMAIN, TAG, 'LiveView completeTask done for id=%{public}d', taskId);
      } catch (error) {
        hilog.error(DOMAIN, TAG, 'LiveView completeTask failed: %{public}s', String(error));
      }
    }).catch((error: Error): void => {
      hilog.error(DOMAIN, TAG, 'LiveView action init wait failed: %{public}s', String(error));
    });
  }

  /** 卡片 postCardAction / 快捷方式 / 通知按钮传入的 targetPage 白名单校验（2.2.0 扩展多触发入口） */
  private resolveTargetPage(want: Want): string {
    try {
      const params = want.parameters;
      const state = ContinuationStateService.getInstance();
      if (params) {
        // 2.2.0 静态桌面快捷方式：shortcutAction = record | todos | calendar
        const shortcutAction = params['shortcutAction'];
        if (typeof shortcutAction === 'string') {
          if (shortcutAction === 'record') {
            state.requestOpenImport();
            return 'pages/Index';
          }
          if (shortcutAction === 'todos') {
            return 'pages/TodoPage';
          }
          if (shortcutAction === 'calendar') {
            return 'pages/CalendarPage';
          }
        }
        // 2.2.0 卡片「记一条」/ 通知栏按钮：openImport=1 拉起首页并自动打开导入面板
        const openImport = params['openImport'];
        if (openImport === '1' || openImport === 1 || openImport === true) {
          state.requestOpenImport();
          return 'pages/Index';
        }
      }
      const value = params ? params['targetPage'] : undefined;
      if (typeof value === 'string') {
        if (value === 'pages/TodoPage' || value === 'pages/Index' || value === 'pages/CalendarPage') {
          return value;
        }
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'resolveTargetPage failed: %{public}s', String(error));
    }
    return '';
  }

  /** 冷启动 onCreate / 热启动 onNewWant 的统一恢复入口 */
  private restoreContinuation(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    const state = ContinuationStateService.getInstance();
    const targetPage = this.resolveTargetPage(want);
    if (targetPage.length > 0) {
      state.setTargetPage(targetPage);
      this.pendingTargetPage = targetPage;
      hilog.info(DOMAIN, TAG, 'Target page from card/deeplink: %{public}s', targetPage);
      // 热启动：已有 windowStage，直接加载目标页
      if (this.windowStageRef !== null && launchParam.launchReason !== AbilityConstant.LaunchReason.CONTINUATION) {
        const stage = this.windowStageRef;
        this.pendingTargetPage = '';
        stage.loadContent(targetPage, (err, data) => {
          hilog.info(DOMAIN, TAG, 'loadContent target page result: %{public}s', String(err.code));
        });
      }
    }

    if (launchParam && launchParam.launchReason === AbilityConstant.LaunchReason.CONTINUATION) {
      const params = want.parameters;
      const draft = params ? params['draftText'] : undefined;
      if (typeof draft === 'string') {
        state.setDraftText(draft);
        state.markRestored();
        hilog.info(DOMAIN, TAG, 'Continuation restored draft, length=%{public}d', draft.length);
      }
    }
  }

  /**
   * ENG-006：应用初始化任务。由 onCreate 点火、onWindowStageCreate 等待。
   * 各项初始化独立 try/catch，失败显式记录且不影响其它项；最终结果汇总到 AppInitResult，
   * 供 onWindowStageCreate 判断"首启状态是否可信"。
   */
  private async initializeApp(): Promise<AppInitResult> {
    const result: AppInitResult = {
      crashLoggerOk: false,
      dbOk: false,
      settingsOk: false,
      settingsInitialized: false
    };

    // 1) CrashLogger 尽可能早初始化（落盘崩溃日志）。
    try {
      await CrashLogger.getInstance().init(this.context);
      result.crashLoggerOk = true;
      hilog.info(DOMAIN, TAG, 'Crash logger initialized');
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Crash logger init failed: %{public}s', String(error));
    }

    // 2) 数据库初始化（DB_VERSION 与表结构保持不变，仅确保 RdbStore 就绪）。
    try {
      const dbHelper = DatabaseHelper.getInstance()!;
      await dbHelper.init(this.context);
      result.dbOk = true;
      hilog.info(DOMAIN, TAG, 'Database init success');
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Database init failed: %{public}s', String(error));
    }

    // 3) 设置服务（Preferences）初始化；这是首启判断的依赖，必须明确成功与否。
    try {
      const settings = SettingsService.getInstance();
      await settings.init(this.context);
      result.settingsOk = true;
      result.settingsInitialized = true;
      hilog.info(DOMAIN, TAG, 'Settings init success');
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Settings init failed: %{public}s', String(error));
    }

    // 3.1) 2.3.0 收口（A3）：账号初始化 + 会话恢复 + 数据 owner 绑定。
    // 必须在 DB 初始化之后执行；失败只记录，不阻塞启动（最坏退回访客数据视图）。
    try {
      const accountService: AccountService = AccountService.getInstance();
      await accountService.init(this.context);
      await accountService.reloginFromStore();
      hilog.info(DOMAIN, TAG, 'Account init/session restore done, loggedIn=%{public}s',
        accountService.isLoggedIn().toString());
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Account init failed (non-blocking): %{public}s', String(error));
    }

    // 4) AI 服务初始化已移至首屏加载之后后台执行（见 onWindowStageCreate）。

    // 消息收录由 NotificationListenerService 承接：仅处理主动粘贴/安全剪贴板/系统分享/语音确认后的文本，
    // 不读取其他应用通知（HarmonyOS 的 SUBSCRIBE_NOTIFICATION 仅对企业穿戴应用开放）。
    hilog.info(DOMAIN, TAG, 'Notification ingest service ready (manual/share channels only)');
    return result;
  }

  /**
   * C18（R17-B）：按持久化的主题偏好设置应用级色彩模式。
   * 使用 ApplicationContext.setColorMode，一次设置对全部页面生效（resources/dark 限定符随之切换）。
   */
  private async applyTheme(): Promise<void> {
    try {
      const mode: string = await SettingsService.getInstance().getThemeMode();
      const appContext = this.context.getApplicationContext();
      if (mode === 'light') {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      } else if (mode === 'dark') {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      } else {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
      }
      hilog.info(DOMAIN, TAG, 'Theme applied: %{public}s', mode);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Apply theme failed (non-blocking): %{public}s', String(error));
    }
  }

  /**
   * V7 B0：默认字体改回 HarmonyOS Sans，去掉全局衬线。
   * 只注册 SourceHanSerifCN 供每屏最多 1 处引语经 Typography.EDITORIAL_FAMILY 显式使用；
   * 全局默认字体固定为 HarmonyOS Sans，任何失败仅降级为系统字体，不阻塞启动。
   */
  private applyGlobalFont(windowStage: window.WindowStage): void {
    try {
      const uiContext: UIContext = windowStage.getMainWindowSync().getUIContext();
      uiContext.getFont().registerFont({
        familyName: 'SourceHanSerifCN',
        familySrc: $rawfile('SourceHanSerifCN-Regular.otf')
      });
      // 仅注册衬线字体供单处引语显式使用；全局默认字体恢复为 HarmonyOS Sans（V7 B0 规范）
      this.context.getApplicationContext().setFont('HarmonyOS Sans');
    } catch (error) {
      try {
        this.context.getApplicationContext().setFont('HarmonyOS Sans');
      } catch (e) {
      }
      hilog.warn(DOMAIN, TAG, 'Editorial serif font registration skipped; global font HarmonyOS Sans');
    }
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'Ability onDestroy');
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    hilog.info(DOMAIN, TAG, 'WindowStageCreate');
    // 热启动卡片跳转 / 接续恢复需要复用 windowStage
    this.windowStageRef = windowStage;

    // ENG-006：等待 onCreate 中点火的同一初始化 Promise。
    // 只有 DatabaseHelper 与 SettingsService 都完成（或明确失败）后，才读取首启状态。
    const initResult = await (this.appInitPromise ?? Promise.resolve<AppInitResult>({
      crashLoggerOk: false,
      dbOk: false,
      settingsOk: false,
      settingsInitialized: false
    }));

    const settings = SettingsService.getInstance();
    // C18：首屏渲染前应用主题，避免闪白/闪黑
    await this.applyTheme();
    let page: string;
    // REJECT2-D：隐私同意职责已移交 AGC 平台隐私托管，包内不再保留自建同意闸门。
    // 首启路由仅按首启标记判断：首次启动进产品引导页，其余情况进首页。
    if (!initResult.settingsInitialized) {
      // Preferences 初始化失败：保守进产品引导页，禁止静默放行首页 / 白屏。
      hilog.error(DOMAIN, TAG,
        'Settings not initialized (preferences init failed). Fail-closed: routing to OnboardingPage.');
      page = 'pages/OnboardingPage';
    } else {
      const isFirstLaunch = await settings.isFirstLaunch();
      page = isFirstLaunch ? 'pages/OnboardingPage' : 'pages/Index';
      hilog.info(DOMAIN, TAG, 'Routing by persisted state: isFirstLaunch=%{public}s -> %{public}s',
        isFirstLaunch.toString(), page);
    }

    // 卡片点击 / 接续恢复指定的目标页优先于默认首页（不再做包内同意拦截清空）。
    if (this.pendingTargetPage.length > 0) {
      page = this.pendingTargetPage;
      this.pendingTargetPage = '';
      hilog.info(DOMAIN, TAG, 'Loading continuation/card target page: %{public}s', page);
    }

    // 无论初始化成功与否，都必须加载一个可见页面，禁止无限白屏。
    await new Promise<void>((resolve: () => void): void => {
      windowStage.loadContent(page, (err, data) => {
        if (err.code) {
          hilog.error(DOMAIN, TAG, 'Failed to load content. Cause: %{public}s', String(err));
        } else {
          hilog.info(DOMAIN, TAG, 'Succeeded in loading content. Data: %{public}s', String(data));
        }
        resolve();
      });
    });

    // R17C-FINAL 模块二：UIContext 在 loadContent 之前为 nullptr（实测日志
    // "Uicontent is nullptr"），故必须在首屏加载完成后注册并全局应用衬线体。
    this.applyGlobalFont(windowStage);

    // ENG-006：首屏加载完成后再后台初始化 AI 服务，避免阻塞首页渲染。
    // AIExtractService.init 仅读取 API 配置并打日志，失败不影响已加载页面。
    new AIExtractService().init()
      .then((): void => {
        hilog.info(DOMAIN, TAG, 'AI service init success (post-load, background)');
      })
      .catch((error: Error): void => {
        hilog.error(DOMAIN, TAG, 'AI service init failed (non-blocking): %{public}s', error.message);
      });

    // TASK-COMP-TECH-ENHANCE-001：端侧 NLP 自检，非阻塞，产出稳定输入/输出日志
    OnDeviceNlpService.getInstance().selfTest().catch((error: Error): void => {
      hilog.warn(DOMAIN, TAG, 'On-device NLP self test failed: %{public}s', error.message);
    });

    // TASK-04：初始化完成后，统一消费冷启动期间暂存的分享 Want。
    // 数据库初始化失败时放弃本轮分享并记录日志。
    if (!initResult.dbOk) {
      hilog.error(DOMAIN, TAG, 'Database init failed, dropping %{public}d pending share wants',
        this.pendingShareWants.length);
      this.pendingShareWants = [];
      return;
    }

    if (this.pendingShareWants.length > 0) {
      hilog.info(DOMAIN, TAG, 'Processing %{public}d queued cold-start share wants',
        this.pendingShareWants.length);
      // FIX-005：调用点补 catch，防止 drainShareQueue 内部异常逃逸为 unhandled rejection
      this.drainShareQueue().catch((error: Error): void => {
        hilog.error(DOMAIN, TAG, 'Cold-start drainShareQueue unhandled: %{public}s', String(error));
      });
    }
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'WindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'Ability onForeground');
    // 2.3.0 鸿蒙7 P1：进入前台清角标（通知请求里 badgeNumber:1 累加的数字在此归零）
    try {
      notificationManager.setBadgeNumber(0).catch((error: Error): void => {
        hilog.warn(DOMAIN, TAG, 'clear badge failed (non-blocking): %{public}s', error.message);
      });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'clear badge threw (non-blocking): %{public}s', String(error));
    }
    // W5-FIX④：移除切回前台时的自动剪贴板探测（静默读取）。
    // 剪贴板内容仅在用户主动点按官方 PasteButton 安全控件后一次性读取。
    // R20 缺口二：切回前台做一次应用锁裁决（开关关闭时零副作用）；
    // 判定结果经 AppLockService pending 标记 + emitter 事件双通道送达 UI 层遮罩。
    this.evaluateAppLock();
    // R22-FINAL：切回前台补一次明暗档广播。系统深浅色在后台切换时，
    // 页面的 isDark/tone（字符串色，不随 $r() 自动反转）会停留在旧档，
    // 造成「浅底浅字」；onConfigurationUpdate 已覆盖前台切换，这里是后台切换兜底。
    notifyColorModeChanged();
  }

  /**
   * R20：应用锁前台拦截（合自历史 6cf11eb，保留 r5 隐私同意校验等其余改动）。
   * 先确保偏好已加载（首次前台可能早于页面初始化），再请求裁决；
   * 任何异常都只记录日志，绝不让应用锁逻辑阻塞或拖垮启动。
   */
  private evaluateAppLock(): void {
    const lockService: AppLockService = AppLockService.getInstance();
    lockService.init(this.context)
      .then((): void => {
        const decision: AppLockDecision = lockService.requestLockOnForeground();
        hilog.info(DOMAIN, TAG, 'AppLock decision: required=%{public}s mode=%{public}s reason=%{public}s',
          decision.required.toString(), decision.mode, decision.reason);
      })
      .catch((error: Error): void => {
        hilog.error(DOMAIN, TAG, 'AppLock evaluation fatal (non-blocking): %{public}s', error.message);
      });
  }

  /**
   * R22-FINAL：系统配置变化（含深浅色切换、语言等）回调。
   * 页面级 isDark/tone 不随 $r() 资源自动反转，必须显式重读 colorMode；
   * 这里统一广播 COLOR_MODE_EVENT_ID，由各持有明暗档的页面订阅刷新。
   */
  onConfigurationUpdate(newConfig: Configuration): void {
    hilog.info(DOMAIN, TAG, 'onConfigurationUpdate: colorMode=%{public}s',
      newConfig.colorMode === undefined ? 'unchanged' : newConfig.colorMode.toString());
    notifyColorModeChanged();
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'Ability onBackground');
  }

  /**
   * TASK-04：应用已运行时收到新分享（热启动）。
   * 暂存 Want 后触发统一消费入口；消费内部会等待 appInitPromise 完成。
   */
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'onNewWant received');
    // 非分享 Want 也要处理接续恢复 / 卡片 targetPage / 实况窗按钮回调
    this.restoreContinuation(want, launchParam);
    this.handleLiveViewAction(want);
    if (!this.isShareWant(want)) {
      return;
    }
    this.pendingShareWants.push(want);
    hilog.info(DOMAIN, TAG, 'Hot-start share want queued, total pending: %{public}d',
      this.pendingShareWants.length);
    // FIX-005：调用点补 catch，防止 drainShareQueue 内部异常逃逸为 unhandled rejection
    this.drainShareQueue().catch((error: Error): void => {
      hilog.error(DOMAIN, TAG, 'Hot-start drainShareQueue unhandled: %{public}s', String(error));
    });
  }

  /**
   * TASK-04：判断 Want 是否为系统分享意图。
   * 仅处理 action 为 ohos.want.action.sendData 的分享请求，其他 Want 不干预。
   */
  private isShareWant(want: Want): boolean {
    return want.action === 'ohos.want.action.sendData';
  }

  /**
   * TASK-04：统一队列消费入口。
   * FIX-005 加固：
   * - appInitPromise 缺失时失败关闭，不伪造 resolve 绕过数据库闸门；
   * - 每个 Want 独立 try-catch，单条解析失败不阻断后续 Want；
   * - 每条文本的 ingestManual 独立 try-catch（保留）；
   * - finally 释放 shareProcessing 后二次检查队列 refill，防止新入队无人消费；
   * - 调用点均补 .catch，杜绝 unhandled rejection。
   * 不记录分享文本本身到日志（隐私保护）。
   */
  private async drainShareQueue(): Promise<void> {
    if (this.shareProcessing) {
      return;
    }
    this.shareProcessing = true;

    try {
      // FIX-005：appInitPromise 缺失时失败关闭，禁止伪造 AppInitResult 绕过数据库闸门
      if (!this.appInitPromise) {
        hilog.error(DOMAIN, TAG, 'appInitPromise is null, dropping %{public}d pending share wants',
          this.pendingShareWants.length);
        this.pendingShareWants = [];
        return;
      }

      const initResult: AppInitResult = await this.appInitPromise;

      if (!initResult.dbOk) {
        hilog.error(DOMAIN, TAG, 'Database not ready (dbOk=false), dropping all pending share wants');
        this.pendingShareWants = [];
        return;
      }

      const listener: NotificationListenerService = this.getShareListener();
      // 2.3.0 收口：分享入口同样注入上下文并恢复数据 owner（否则分享入库会落到 guest）
      await listener.ensureReady(this.context);

      while (this.pendingShareWants.length > 0) {
        const want: Want = this.pendingShareWants.shift()!;
        // FIX-005：每个 Want 独立 try-catch，单条解析失败不阻断后续 Want
        let texts: string[] = [];
        try {
          texts = await this.parseShareTexts(want);
        } catch (error) {
          hilog.error(DOMAIN, TAG, 'Parse share want failed, skipping: %{public}s', String(error));
          continue;
        }
        for (const text of texts) {
          // 2.2.0 项5：分享进来的聊天记录转储一次可能含多条消息，逐条拆开入库
          let parts: SplitMessage[] = [];
          try {
            parts = splitMessages(text);
          } catch (parseError) {
            hilog.warn(DOMAIN, TAG, 'split shared text failed, fallback to single: %{public}s', String(parseError));
          }
          if (parts.length === 0) {
            parts = [{ sender: '', time: '', content: text }];
          }
          for (const part of parts) {
            if (part.content.length === 0) {
              continue;
            }
            try {
              await listener.ingestManual(part.content, '分享', 'share.ingress', part.sender);
            } catch (error) {
              hilog.error(DOMAIN, TAG, 'Share ingest failed for one entry: %{public}s', String(error));
            }
          }
        }
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Drain share queue fatal: %{public}s', String(error));
      // 致命异常时清空队列，防止悬挂的 pendingWant 永久占用内存
      this.pendingShareWants = [];
    } finally {
      this.shareProcessing = false;
      // FIX-005：二次检查——如果在本次消费期间（await 让出事件循环时）队列被 refilled，
      // 而消费者即将退出，必须重新触发消费，否则新 Want 无人处理。
      // 此时 shareProcessing 已释放，新调用会正常进入并设置 shareProcessing=true。
      if (this.pendingShareWants.length > 0) {
        hilog.info(DOMAIN, TAG, 'Queue refilled during drain, re-triggering consumer: %{public}d pending',
          this.pendingShareWants.length);
        // 不 await，异步重新启动；调用点 .catch 已兜底
        this.drainShareQueue().catch((error: Error): void => {
          hilog.error(DOMAIN, TAG, 'Re-trigger drain after refill failed: %{public}s', String(error));
        });
      }
    }
  }

  /**
   * TASK-04：从 Want 中解析分享文本记录。
   * SDK 依据：SharedRecord.utd (string) + SharedRecord.content (string, 可选)。
   * 接受 general.text 和 general.plain-text 两种 UTD，过滤空内容。
   */
  private async parseShareTexts(want: Want): Promise<string[]> {
    try {
      const sharedData: systemShare.SharedData = await systemShare.getSharedData(want);
      const records: systemShare.SharedRecord[] = sharedData.getRecords();
      const texts: string[] = [];
      for (const record of records) {
        const utd: string = record.utd;
        if (utd === 'general.text' || utd === 'general.plain-text') {
          const content: string = record.content ?? '';
          const trimmed: string = content.trim();
          if (trimmed.length > 0) {
            texts.push(trimmed);
          }
        }
      }
      return texts;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'getSharedData failed: %{public}s', String(error));
      return [];
    }
  }

  /**
   * TASK-04：懒加载分享专用 listener。
   * 必须在 DatabaseHelper 初始化完成后调用，避免 NotificationDao 构造时 getInstance() 为 null。
   */
  private getShareListener(): NotificationListenerService {
    if (!this.shareListener) {
      this.shareListener = new NotificationListenerService();
    }
    return this.shareListener;
  }
}
