import { IntelligenceDao, ActivityStats } from '../database/IntelligenceDao';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { DateUtils } from '../utils/DateUtils';
import { SettingsService } from '../utils/SettingsService';
import { ProfilePage } from './ProfilePage';
import { InsightsPage } from './InsightsPage';
import { ItemsPage } from './ItemsPage';
import { ChatPage } from './ChatPage';
import { subscribeDataChanged, unsubscribeDataChanged, notifyDataChanged } from '../services/DataRefreshBus';
import { TextModifier, uiMaterial } from '@kit.ArkUI';
import { promptAction, router } from '@kit.ArkUI';
import { vibrator } from '@kit.SensorServiceKit';
import { pasteboard, emitter, deviceInfo } from '@kit.BasicServicesKit';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { NotificationListenerService } from '../services/NotificationListenerService';
import { DataResetService } from '../services/DataResetService';
import { ErrorState } from '../components/ErrorState';
import { Spacing, Radius, FontSize, Layout, Typography, MotionToken, ShadowToken, Weight, Themes, ThemePalette, ThemeTone } from '../constants/DesignTokens';
import { PosterHeader } from '../components/PosterHeader';
import { ThemeService, COLOR_MODE_EVENT_ID, readIsDarkSync } from '../services/ThemeService';
import { AIGreetingService, GreetingStats, AiTextResult } from '../services/AIGreetingService';
import { AgentPreferenceService } from '../services/AgentPreferenceService';
import { LiveViewService, LiveViewState } from '../services/LiveViewService';
import { ContinuationStateService } from '../services/ContinuationStateService';
import { AppLockService, APP_LOCK_EVENT_ID, LOCK_MODE_SYSTEM, LOCK_MODE_SIMULATED, LOCK_MODE_PASSWORD, AuthOutcome } from '../services/AppLockService';
import { AppPasswordService } from '../services/AppPasswordService';
import { ClipboardService, ClipProbeResult } from '../services/ClipboardService';
import { WindowMetricsService, WindowMetrics } from '../services/WindowMetricsService';
import { EmptyState } from '../components/EmptyState';
import { AppButton } from '../components/AppButton';
import { showDangerConfirm } from '../components/DangerDialog';
import { WideNavigationRail } from '../components/WideNavigationRail';
import { TodoDetail } from './TodoDetail';
import { splitMessages, SplitMessage } from '../utils/MessageSplitter';
import { getTriggerMethods, TriggerMethodInfo } from '../constants/TriggerMethods';
import { VoiceInputService } from '../services/VoiceInputService';
import { InsightShareService } from '../services/InsightShareService';
import { ReminderService } from '../services/ReminderService';

/**
 * R22-FINAL 合规裁决：场景一（AI 提炼进度）实况窗推送开关，默认【关闭】。
 * 背景：官方 LiveView 场景清单中无对应 EVENT，AGC 权益申请大概率被拒；
 * 关闭后仅保留页内降级进度条（lvFallback 分支），业务链路零影响。
 * 场景二（专注计时 TIMER）合规，不受此开关影响。
 * 真机如需演示推送：改回 true 即可（LiveViewService 代码链路完整保留）。
 */
const LV_SCENE1_PUSH_ENABLED: boolean = false;

@Entry
@ComponentV2
struct Index {
  @Local currentTab: number = 0;
  /** R28 首页双栏：左侧选中条目 id（0 = 未选中，右栏显示 EmptyState） */
  @Local homeSelectedId: number = 0; // R23-IA 底部 Dock：首页/事项/洞察/AI助理/我的
  /**
   * R25：系统底部避让高度（vp）。
   *
   * 背景：`expandSafeArea([SYSTEM],[BOTTOM])` 把内容画到物理底边后，固定 24vp 的
   * Dock 底距在带手势条/三键导航的设备上会被顶进系统区，视觉上就是「底部露馅 +
   * 胶囊被小白条压住」。固定常量不可能覆盖所有设备，必须向窗口要真实避让区。
   *
   * @Provider 下发给子页（@Consumer('bottomInset')），测量完成后整棵子树一起刷新；
   * 被路由打开的页面（详情/设置）走 WindowMetricsService 的静态值，同样已测量。
   */
  @Provider('bottomInset') bottomInset: number = 0;
  /** R35：动态顶部安全区（状态栏/挖孔区实际高度），驱动右栏 spacer */
  @Local topInset: number = 0;
  /** R25：平板宽屏（>=840vp）——分栏布局开关，下发给「事项」页 */
  @Local isWide: boolean = false;
  /** R37：窗口尺寸变化监听的注销函数（aboutToAppear 注册 / aboutToDisappear 注销） */
  private windowMetricsOff: (() => void) | undefined = undefined;
  // R21-LIVEVIEW：实况窗降级态。真机能起实况窗时这三个值不参与渲染；
  // 模拟器 / 无权益时退化为导入卡下方的一条页面内进度条。
  @Local lvActive: boolean = false;
  @Local lvFallback: boolean = false;
  @Local lvProgress: number = 0;
  @Local categoryTabIndex: number = 0; // 首页内部分类Tab：全部/@我/待办/重要
  @Local mentionCount: number = 0;
  @Local todoCount: number = 0;
  @Local completedCount: number = 0;
  @Local weekActivity: number[] = [0, 0, 0, 0, 0, 0, 0];
  @Local importantCount: number = 0;
  @Local todayItems: IntelligenceItem[] = [];
  @Local filteredItems: IntelligenceItem[] = [];
  @Local isLoading: boolean = false;
  @Local loadError: boolean = false;
  @Local showMorningBrief: boolean = false;
  @Local lastBriefDate: string = '';
  @Local injectText: string = '';
  /** R36：首页「手动导入群消息」半模态面板开关（入口卡片点开） */
  @Local showImportSheet: boolean = false;
  /** 2.2.0 项5：一次粘贴多条消息 → 拆条预览确认（≥2 条时非空） */
  @Local batchMessages: SplitMessage[] = [];
  @Local batchSelected: boolean[] = [];
  /** 2.2.0 项9：记录方式清单面板开关 */
  @Local showTriggerSheet: boolean = false;
  @Local triggerMethods: TriggerMethodInfo[] = getTriggerMethods();
  /** 2.2.0 项4：小艺语音输入录音中标记 */
  @Local voiceListening: boolean = false;
  private voiceService: VoiceInputService = VoiceInputService.getInstance();
  private insightShare: InsightShareService = InsightShareService.getInstance();
  @Local themeMode: string = 'system'; // C18：system / light / dark
  @Local isClearing: boolean = false;
  // R19 画报区：问候语/日期/摘要均在 aboutToAppear + onPageShow + 数据刷新后重算
  @Local greeting: string = '你好';
  @Local dateLabel: string = '';
  // R19-2：主题（运行时）+ AI 文案 + 截止提示 + 标签切换动模糊
  @Local palette: ThemePalette = Themes.HEARTHLY;
  @Local tone: ThemeTone = Themes.HEARTHLY.light;
  /** R29-BUGFIX：全局主题强调色——@StorageLink 驱动，切换主题即时刷新 */
  @Local themeAccent: string = '#6D28A6';
  @Local themeAccentSoft: string = '#F1E8F8';
  @Local isDark: boolean = false;
  @Local aiText: string = '';
  @Local aiSource: string = 'rule';
  @Local dueHint: string = '';
  @Local chipBlur: number = 0;
  private themeService: ThemeService = ThemeService.getInstance();
  private aiGreeting: AIGreetingService = new AIGreetingService();
  private aiGenerating: boolean = false;
  private aiLastSignature: string = '';
  // R19-3：提炼偏好
  // R22-FINAL 死代码清理：agentTip / agentTipSource / agentOverdue 随
  // buildAgentTipCard 链路一并删除（见 refreshData 注释）
  @Local extractPref: string = '';
  private agentPref: AgentPreferenceService = AgentPreferenceService.getInstance();
  // ===== R20 缺口三：剪贴板智能感知 =====
  @Local clipVisible: boolean = false;
  @Local clipText: string = '';
  /** detected=自动读到了新文本；secure=系统未授权静默读取，改用官方粘贴安全控件 */
  @Local clipMode: string = 'detected';
  @Local clipStatus: string = '';
  private clipboardService: ClipboardService = ClipboardService.getInstance();
  /** 本次进程内「安全控件」提示只出现一次，避免每次切前台都打扰 */
  private clipSecureShown: boolean = false;
  // ===== R20 应用锁拦截遮罩（合自历史 6cf11eb）=====
  @Local lockVisible: boolean = false;
  @Local lockMode: string = LOCK_MODE_SIMULATED;
  @Local lockStatus: string = '';
  @Local lockBusy: boolean = false;
  private lockService: AppLockService = AppLockService.getInstance();
  /** 密码兜底——生物识别不可用/失败时的唯一活路（Asset 加密存储） */
  private pwdService: AppPasswordService = AppPasswordService.getInstance();
  @Local lockPwd: string = '';
  @Local lockPwdError: string = '';
  @Local hasAppPassword: boolean = false;
  /** 密码防穷举：连续输错 5 次锁定 60 秒（UI 层节流，不进库不进网） */
  @Local pwdFailCount: number = 0;
  private pwdLockUntil: number = 0;
  private lockSubscribed: boolean = false;
  private lockEventCallback: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    if (this.lockService.consumePending()) {
      this.showLockOverlay();
    }
  };
  private colorSubscribed: boolean = false;
  /**
   * R22-FINAL：明暗档变化事件（系统深浅色切换 / setColorMode 强制切换）。
   * isDark/tone 是字符串色，不随 $r() 自动反转，必须重读后 applyTone，
   * 否则 PosterHeader 渐变停留在旧档 → 深色下「浅底浅字」。
   */
  private colorEventCallback: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.refreshColorMode();
    // 2.3.6：主题色切换同样走 COLOR_MODE_EVENT_ID（ProfilePage.setTheme 持久化后广播）。
    // 只在 Tabs.onChange 里 reloadTheme 会让 Dock 选中胶囊停留上一套主题色直到切页；
    // 收到广播立即重读 palette，保证「我的」里点下新主题时 Dock 同帧跟上。
    this.reloadTheme();
  };
  /** 首页分类标签（R19：由 Tabs 改为标签行，避免 Tabs 内嵌 List 造成嵌套滚动） */
  private categoryLabels: string[] = ['全部', '@我', '待办', '重要', '其他'];
  /** 2.3.0 收口（R9）：Dock 沉浸材质是否可用（false 时走 .barBackgroundColor 主题实色兜底） */
  @Local materialAvailable: boolean = false;
  private notificationListener: NotificationListenerService = new NotificationListenerService();
  private navStack: NavPathStack = new NavPathStack();
  private intelligenceDao: IntelligenceDao = new IntelligenceDao();
  private settingsService: SettingsService = SettingsService.getInstance();
  private dataResetService: DataResetService = DataResetService.getInstance();

  /** R23：跨页数据变更订阅——详情页加子待办后首页统计与简报要跟着变 */
  private onDataChanged: (data: emitter.EventData) => void = (data: emitter.EventData): void => {
    this.refreshData();
  };

  async aboutToAppear(): Promise<void> {
    subscribeDataChanged(this.onDataChanged);
    // R25：窗口几何优先测——Dock / 底部渐隐 / 所有 List 的底部避让都依赖它
    await this.applyWindowMetrics();
    // R37：运行中旋转 / 折叠展开 / 分屏拖动（拖过 840vp 阈值）走事件驱动，
    // onForeground 兜底重测只覆盖「离开过前台」的场景，二者互补不冲突。
    this.windowMetricsOff = WindowMetricsService.listen(this.getUIContext(), (m: WindowMetrics) => {
      this.applyMetrics(m);
    });
    // 接续恢复：对端迁移过来的首页草稿
    const restoredDraft = ContinuationStateService.getInstance().getDraftText();
    if (restoredDraft.length > 0) {
      this.injectText = restoredDraft;
    }
    this.detectMaterial();
    // R19-2：主题预设 + 明暗档位（决定用哪套渐变/强调色）
    const hostCtx = this.getUIContext().getHostContext();
    if (hostCtx) {
      await this.themeService.init(hostCtx);
      this.palette = await this.themeService.getPalette();
      this.isDark = readIsDarkSync(hostCtx);
    }
    this.applyTone();
    if (hostCtx) {
      await this.agentPref.init(hostCtx);
      this.extractPref = await this.agentPref.getExtractPref();
    }
    // W5-FIX⑤（驳回·应用功能4）：上架版首启必须为干净空态，移除首装自动播种演示数据。
    // 原 R39 的首启播种调用已停用；演示数据服务已整体删除，首启路径不自动生成记录。
    // R19：首帧先给出问候语与日期（此时统计尚未加载，摘要文案会在 refreshData 后重算）
    this.refreshGreeting();
    try {
      this.themeMode = await this.settingsService.getThemeMode();
    } catch (error) {
      this.themeMode = 'system';
    }
    await this.refreshData();
    await this.checkMorningBrief();
    // 剪贴板服务初始化（仅用户主动粘贴时读取）
    if (hostCtx) {
      await this.clipboardService.init(hostCtx);
      await this.lockService.init(hostCtx);
    }
    this.subscribeLockEvent();
    // 冷启动时 Ability 的前台回调可能早于本页挂载，这里补消费一次 pending 标记
    this.checkAppLock();
    this.subscribeColorMode();
  }

  /** R25：测量窗口几何（底部安全区 / 宽度），结果驱动 Dock 与列表避让 */
  private async applyWindowMetrics(): Promise<void> {
    try {
      const m: WindowMetrics = await WindowMetricsService.measure(this.getUIContext());
      this.applyMetrics(m);
    } catch (error) {
      console.error('applyWindowMetrics failed: ' + String(error));
    }
  }

  /** R37：把一次测量结果落到响应式字段；首测与窗口尺寸事件共用同一入口 */
  private applyMetrics(m: WindowMetrics): void {
    this.bottomInset = Math.round(m.avoidBottomVp);
    this.topInset = Math.round(m.avoidTopVp);
    this.isWide = m.wide;
  }

  /** Dock 底部内边距：安全区 + 12vp 呼吸位，且不小于设计基线 */
  private dockBottom(): number {
    return Math.max(Layout.TAB_BAR_BOTTOM_MARGIN, this.bottomInset + 12);
  }

  /** 底部渐隐遮罩高度：盖住 Dock 底距 + 胶囊 + 过渡段 */
  private fadeHeight(): number {
    return this.dockBottom() + Layout.TAB_BAR_HEIGHT + 44;
  }

  /** 所有主 List 的底部避让：基线 120vp + 系统避让高度 */
  private listClearance(): number {
    return Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset;
  }

  /** R22-FINAL：订阅明暗档变化（系统深浅色切换 / setColorMode 后刷新 tone） */
  private subscribeColorMode(): void {
    if (!this.colorSubscribed) {
      try {
        emitter.on({ eventId: COLOR_MODE_EVENT_ID }, this.colorEventCallback);
        this.colorSubscribed = true;
      } catch (error) {
        console.error('subscribe color mode event failed: ' + String(error));
      }
    }
  }

  /** 订阅应用锁事件：切回前台时 EntryAbility 发出，页面即时弹遮罩 */
  private subscribeLockEvent(): void {
    if (this.lockSubscribed) {
      return;
    }
    try {
      emitter.on({ eventId: APP_LOCK_EVENT_ID }, this.lockEventCallback);
      this.lockSubscribed = true;
    } catch (error) {
      console.error('subscribe lock event failed: ' + String(error));
    }
  }

  /** 消费一次应用锁 pending 标记（无标记则零副作用） */
  private checkAppLock(): void {
    if (this.lockVisible) {
      return;
    }
    if (this.lockService.consumePending()) {
      this.showLockOverlay();
    }
  }

  /**
   * R25-D1：显示应用锁遮罩（三分流，杜绝死锁）。
   * 有生物识别 → SYSTEM（系统弹窗，失败可切密码）；
   * 无生物识别但有密码 → PASSWORD；都没有 → SIMULATED（显式打桩）。
   * 三种模式一律保留「退出应用」逃生路。
   */
  private async showLockOverlay(): Promise<void> {
    if (this.lockVisible) {
      return;
    }
    const available: boolean = this.lockService.isBiometricAvailable();
    this.hasAppPassword = await this.pwdService.hasPassword();
    this.lockPwd = '';
    this.lockPwdError = '';
    this.lockVisible = true;
    if (available) {
      this.lockMode = LOCK_MODE_SYSTEM;
      this.lockStatus = '正在请求系统指纹/面容验证…';
      this.runSystemAuth();
      return;
    }
    if (this.hasAppPassword) {
      this.lockMode = LOCK_MODE_PASSWORD;
      this.lockStatus = '当前设备无生物识别，请输入应用锁密码';
      return;
    }
    this.lockMode = LOCK_MODE_SIMULATED;
    this.lockStatus = '当前设备无生物识别硬件，使用模拟验证（打桩）';
  }

  /** system 模式验证失败后的备用路径：切到密码输入 */
  private async usePasswordUnlock(): Promise<void> {
    this.hasAppPassword = await this.pwdService.hasPassword();
    this.lockPwd = '';
    this.lockPwdError = '';
    this.lockBusy = false;
    this.lockMode = LOCK_MODE_PASSWORD;
    this.lockStatus = this.hasAppPassword
      ? '请输入应用锁密码'
      : '尚未设置应用锁密码，请先退出应用，到「我的 → 应用锁密码」设置';
  }

  /** 密码解锁：Asset 里的 salt+SHA256 比对，成功才放行。R26 加防穷举节流 */
  private async submitPassword(): Promise<void> {
    if (this.lockBusy) {
      return;
    }
    const nowMs: number = Date.now();
    if (nowMs < this.pwdLockUntil) {
      const remainSec: number = Math.ceil((this.pwdLockUntil - nowMs) / 1000);
      this.lockPwdError = '尝试次数过多，请 ' + remainSec.toString() + ' 秒后再试';
      return;
    }
    if (!this.pwdService.isValidFormat(this.lockPwd)) {
      this.lockPwdError = '密码为 4–6 位数字';
      return;
    }
    this.lockBusy = true;
    const ok: boolean = await this.pwdService.verifyPassword(this.lockPwd);
    this.lockBusy = false;
    if (ok) {
      this.pwdFailCount = 0;
      this.pwdLockUntil = 0;
      this.lockService.markUnlocked();
      this.lockVisible = false;
      this.lockStatus = '';
      this.lockPwd = '';
      this.lockPwdError = '';
      promptAction.showToast({ message: '密码验证通过，已解锁' });
      return;
    }
    this.pwdFailCount = this.pwdFailCount + 1;
    if (this.pwdFailCount >= 5) {
      this.pwdFailCount = 0;
      this.pwdLockUntil = nowMs + 60 * 1000;
      this.lockPwd = '';
      this.lockPwdError = '连续 5 次错误，已锁定 60 秒';
      return;
    }
    this.lockPwdError = '密码不正确（' + this.pwdFailCount.toString() + '/5），请重试';
  }

  private runSystemAuth(): void {
    if (this.lockBusy) {
      return;
    }
    this.lockBusy = true;
    this.lockService.authenticate((outcome: AuthOutcome): void => {
      this.lockBusy = false;
      if (outcome.ok) {
        this.lockVisible = false;
        this.lockStatus = '';
      } else {
        this.lockStatus = outcome.message + '，可改用应用锁密码或退出应用';
      }
    });
  }

  /** 模拟验证通过（仅无生物识别且未设密码的设备使用） */
  private simulatedPass(): void {
    this.lockService.markUnlocked();
    this.lockVisible = false;
    this.lockStatus = '';
    promptAction.showToast({ message: '模拟验证通过，已解锁' });
  }

  /** 真逃生路：先取消系统认证，再 terminateSelf；保证任何遮罩下都有出口 */
  private exitApp(): void {
    this.lockService.cancelAuth();
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (ctx) {
      ctx.terminateSelf();
    }
  }

  /**
   * R20-CLIPBOARD-SENSE-001：读取剪贴板并决定是否弹提示卡。
   *
   * 系统约束（均已实证）：
   * 1. `getData()` 自 API 12 起要求 `ohos.permission.READ_PASTEBOARD`（system_basic + user_grant），
   *    普通三方应用无法申请 → 静默读取拿不到正文（`probe raw length=-1`，且不抛错）。
   * 2. `hasData()` 无需权限且可信（客户机 clearData 后 true→false 双向验证）。
   * 3. 模拟器与宿主之间是**拉取式**剪贴板桥接：未授权粘贴前客户机剪贴板确实为空，
   *    因此宿主复制的文字在 `hasData()` 上表现为 false（真机不存在这一层，复制即落地）。
   *
   * 由此产生三种证据强度，措辞必须与证据一致，绝不超证据宣称：
   *   - detected：真读到了新文本 → 「检测到剪贴板新内容」+ 一键提炼；
   *   - ready   ：hasData=true 但读不到正文 → 「检测到剪贴板内容」+ 安全控件粘贴；
   *   - hint    ：hasData=false（可能是真机空剪贴板，也可能是桥接未拉取）→ 只说
   *               「复制了消息？」，不谎称"检测到"。
   */
  private async probeClipboard(fromForeground: boolean = false): Promise<void> {
    try {
      const result: ClipProbeResult = await this.clipboardService.probe();
      if (result.found) {
        this.clipMode = 'detected';
        this.clipText = result.text;
        this.clipStatus = '';
        this.clipVisible = true;
        return;
      }
      if (!fromForeground) {
        return;
      }
      // 已确认「没有新内容」（太短 / 与上次相同）：一律不打扰
      if (result.reason === 'too-short' || result.reason === 'duplicate') {
        return;
      }
      if (this.clipSecureShown) {
        return;
      }
      // 用户刚点过「忽略」→ 静默期内不再打扰
      const snoozedLeft: number = await this.clipboardService.snoozedLeft();
      if (snoozedLeft > 0) {
        console.info('clipboard probe: snoozed, left(ms)=' + snoozedLeft);
        return;
      }
      const has: boolean = await this.clipboardService.hasContent();
      this.clipSecureShown = true;
      this.clipMode = has ? 'ready' : 'hint';
      this.clipText = '';
      this.clipStatus = '';
      this.clipVisible = true;
    } catch (error) {
      console.error('clipboard probe failed: ' + String(error));
    }
  }

  /** 安全控件授权成功后：立刻读取一次并走同一条提炼链路 */
  private async readAfterPasteAuth(): Promise<void> {
    this.clipVisible = false;
    const result: ClipProbeResult = await this.clipboardService.probe();
    if (!result.found) {
      promptAction.showToast({ message: '剪贴板没有可提炼的长文本' });
      return;
    }
    this.injectText = result.text;
    ContinuationStateService.getInstance().setDraftText(result.text);
    await this.injectTestMessage();
  }

  /** 点击「提炼」：自动回填输入框并直接触发 AI 提炼链路 */
  private async consumeClipboard(): Promise<void> {
    const text: string = this.clipText;
    this.clipVisible = false;
    if (text.length === 0) {
      return;
    }
    this.injectText = text;
    ContinuationStateService.getInstance().setDraftText(text);
    await this.injectTestMessage();
  }

  /** 点击「忽略」：记录指纹，同一段文本不再打扰 */
  private async dismissClipboard(): Promise<void> {
    const text: string = this.clipText;
    this.clipVisible = false;
    if (text.length > 0) {
      await this.clipboardService.dismiss(text);
    }
  }

  /**
   * Dock 材质运行时探测（2.3.0 收口 R9：SDK 已升级到 API 26，恢复真实探测，不再恒 false）。
   * 三层防线：
   * 1) API 版本闸门：deviceInfo.apiAvailable('26.0.0') 为 false 时直接走实色兜底；
   * 2) 配置意图层：uiMaterial.getMaterialInfo().state === MaterialState.DISABLE 时走实色兜底；
   * 3) 运行时层：try 构造 ImmersiveMaterial 探测，抛错视为设备不支持 → 实色兜底。
   * 任一层失败都收敛到 materialAvailable=false，由 .barBackgroundColor 主题卡片色兜底，
   * 并让 systemMaterial 传 undefined（不引用材质），避免低算力/老设备白底或崩溃。
   */
  private detectMaterial(): void {
    let apiOk: boolean = false;
    try {
      apiOk = deviceInfo.apiAvailable('26.0.0');
    } catch (error) {
      apiOk = false;
    }
    if (!apiOk) {
      this.materialAvailable = false;
      return;
    }
    try {
      const info: uiMaterial.MaterialInfo = uiMaterial.getMaterialInfo();
      if (info.state === uiMaterial.MaterialState.DISABLE) {
        this.materialAvailable = false;
        return;
      }
    } catch (error) {
      this.materialAvailable = false;
      return;
    }
    try {
      const probe: uiMaterial.ImmersiveMaterial = new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.THIN
      });
      this.materialAvailable = probe instanceof uiMaterial.ImmersiveMaterial;
    } catch (error) {
      this.materialAvailable = false;
    }
  }

  /** 从系统设置 / 后台返回时重检权限，并刷新列表 */
  aboutToDisappear(): void {
    unsubscribeDataChanged(this.onDataChanged);
    // R37：注销窗口尺寸监听，避免页面销毁后回调空壳
    if (this.windowMetricsOff !== undefined) {
      this.windowMetricsOff();
      this.windowMetricsOff = undefined;
    }
    // 应用锁事件退订，避免悬挂回调
    // 2.2.0：离开首页时安全停止语音输入（避免麦克风占用）
    if (this.voiceListening) {
      this.voiceService.cancel();
      this.voiceListening = false;
    }
    if (this.lockSubscribed) {
      try {
        emitter.off(APP_LOCK_EVENT_ID, this.lockEventCallback);
        this.lockSubscribed = false;
      } catch (error) {
        // 卸载路径不抛错
      }
    }
  }

  onPageShow(): void {
    // R19：回到首页刷新数据；问候语与 AI 文案在 refreshData 完成后一并重算
    this.refreshData();
    // R20：切回前台的瞬间做应用锁拦截判定（pending 标记消费）
    this.checkAppLock();
    // R22-FINAL：兜底重读明暗档（onConfigurationUpdate/前台广播的补充路径）
    this.refreshColorMode();
    // R25：兜底重测窗口几何（横竖屏切换 / 折叠屏展开 / 分屏调整后安全区会变）
    this.applyWindowMetrics();
    // 2.2.0 多种触发记录方式：桌面快捷方式「记一条消息」/ 卡片「＋记一条」/ 通知栏按钮
    // 拉起首页时自动打开导入面板（一次性消费，避免每次进首页都弹）
    if (ContinuationStateService.getInstance().consumeOpenImportRequest()) {
      this.currentTab = 0;
      this.showImportSheet = true;
    }
  }

  async checkMorningBrief(): Promise<void> {
    const today = new Date().toDateString();
    this.lastBriefDate = await this.settingsService.getBriefDismissedDate();
    const hasData = this.mentionCount + this.todoCount + this.importantCount > 0;
    // 当天关闭过就不再弹出，状态持久化在 preferences
    this.showMorningBrief = hasData && this.lastBriefDate !== today;
  }

  async closeMorningBrief(): Promise<void> {
    this.showMorningBrief = false;
    const today = new Date().toDateString();
    this.lastBriefDate = today;
    await this.settingsService.setBriefDismissedDate(today);
  }

  async refreshData(): Promise<void> {
    this.isLoading = true;
    this.loadError = false;
    try {
      const stats = await this.intelligenceDao.getStats();
      this.mentionCount = stats.mentionCount;
      this.todoCount = stats.todoCount;
      this.importantCount = stats.importantCount;
      this.todayItems = await this.intelligenceDao.getTodaySummary();
      // BENTO：完成数与周活跃度由 SQL 聚合得出（不再全表拉取到 UI 层计算）
      const activity: ActivityStats = await this.intelligenceDao.getActivityStats(
        Date.now(), 24 * 60 * 60 * 1000
      );
      this.completedCount = activity.completedCount;
      this.weekActivity = activity.weekActivity;
      this.filterByTab();
    } catch (error) {
      // ENG-005-R2：区分「无数据」与「查询失败」，避免把故障显示成「暂无情报」
      this.loadError = true;
      promptAction.showToast({ message: '数据加载失败，请重试' });
      console.error('Refresh failed: ' + String(error));
    }
    this.isLoading = false;
    // R19：计数变化后重算画报区文案（"今天有 N 项待办"必须与真实数据一致）；
    // AI 文案只在数据就绪后生成一次，避免用零统计发请求、也避免重复调用。
    this.refreshGreeting();
    this.generateAiText();
    // R22-FINAL 死代码清理：buildAgentTipCard 已在 R21-DEDUP 摘除出渲染树，
    // 其配套 generateAgentTip 链路（每次刷新白白发一次 LLM 请求）一并删除。
  }

  /**
   * R19 画报区文案重算：按当前时刻给出问候语，并按真实统计生成一句话摘要。
   * 纯展示计算，不读写任何持久化状态；在 aboutToAppear / onPageShow / 数据刷新后各调用一次。
   */
  private refreshGreeting(): void {
    const now = new Date();
    const hour = now.getHours();
    let greet = '夜深了';
    if (hour >= 5 && hour < 11) {
      greet = '早上好';
    } else if (hour >= 11 && hour < 14) {
      greet = '中午好';
    } else if (hour >= 14 && hour < 18) {
      greet = '下午好';
    } else if (hour >= 18 && hour < 23) {
      greet = '晚上好';
    }
    this.greeting = greet;
    this.dateLabel = `${now.getMonth() + 1}月${now.getDate()}日`;
    this.dueHint = this.computeDueHint();

    // 先给一句本地兜底文案（无网络/无密钥时这就是最终结果），再异步尝试 AI 升级。
    // 口径诚实：todoCount 来自 getStats()，是「全部未处理」而非「今日待办」。
    const todo = this.todoCount;
    const today = this.todayItems.length;
    if (todo > 0) {
      this.aiText = `全部还有 ${todo} 项待办未处理，今天新增 ${today} 条情报。`;
    } else if (today > 0) {
      this.aiText = `今天新增 ${today} 条情报，暂时没有未处理的待办。`;
    } else {
      this.aiText = '今天还没有新情报，粘一条群消息试试。';
    }
    this.aiSource = 'rule';
    // 注意：这里不再触发 AI 请求。AI 文案必须在数据加载完成后生成一次
    // （曾经在 aboutToAppear 阶段用"零统计"发请求，导致文案与真实数字自相矛盾）。
  }

  /** 主题切换后同步 tone（浅色/深色两档） */
  private applyTone(): void {
    this.tone = Themes.tone(this.palette, this.isDark);
    this.themeAccent = this.tone.accent;
    this.themeAccentSoft = this.tone.accentSoft;
    // R30：全局主题色强收口——写入 AppStorage，任何组件无需 @Param 传参即可读到。
    // 这是治本之策：深层组件漏传 @Param 时，fallback 到 AppStorage 而非静态绿色。
    AppStorage.setOrCreate('themeAccent', this.tone.accent);
    AppStorage.setOrCreate('themeAccentSoft', this.tone.accentSoft);
    AppStorage.setOrCreate('isDarkMode', this.isDark);
  }

  /**
   * R22-FINAL：重读当前明暗档并刷新 tone。
   * 系统深浅色切换（或 setTheme 强制切换）后必须调用，否则 $r() 文字已反转
   * 而 PosterHeader 渐变仍是旧档 → 深色下「浅底浅字」。
   */
  private refreshColorMode(): void {
    const hostCtx = this.getUIContext().getHostContext();
    if (!hostCtx) {
      return;
    }
    this.isDark = readIsDarkSync(hostCtx);
    this.applyTone();
  }

  /**
   * R21-COLOR-FIX：从持久化重新读一次主题并刷新 tone。
   *
   * 为什么需要：主题在「我的」页切换后，只写了 Preferences + 更新了 ProfilePage 自己的
   * tone；Index 的 this.palette 是启动时读的快照，不会自己变 ——
   * 于是出现「设置里选了深海蓝，Dock 还是绿的」这种配色割裂。
   * 这里在每次切 Tab 时重读一次，保证用户切完主题回到首页，Dock / 胶囊 / 主按钮同步变色。
   */
  async reloadTheme(): Promise<void> {
    const palette: ThemePalette = await this.themeService.getPalette();
    if (palette.id !== this.palette.id) {
      this.palette = palette;
      this.applyTone();
    }
  }

  async setThemePreset(id: string): Promise<void> {
    this.palette = Themes.byId(id);
    this.applyTone();
    await this.themeService.setPresetId(id);
  }

  /** 今日待办里最早的截止时间，格式「11月20日 17:00」；无有效截止返回空串 */
  private computeDueHint(): string {
    let earliest: number = 0;
    let raw: string = '';
    for (let i = 0; i < this.todayItems.length; i++) {
      const item: IntelligenceItem = this.todayItems[i];
      if (!item.hasAction || item.isCompleted) {
        continue;
      }
      const due: string = item.dueTime ?? '';
      if (due.length === 0) {
        continue;
      }
      const ts: number = new Date(due.replace(/-/g, '/')).getTime();
      if (isNaN(ts)) {
        continue;
      }
      if (earliest === 0 || ts < earliest) {
        earliest = ts;
        const d: Date = new Date(ts);
        const hh: string = d.getHours() < 10 ? ('0' + d.getHours()) : d.getHours().toString();
        const mm: string = d.getMinutes() < 10 ? ('0' + d.getMinutes()) : d.getMinutes().toString();
        raw = `${d.getMonth() + 1}月${d.getDate()}日 ${hh}:${mm}`;
      }
    }
    return raw;
  }

  /** AI 问候：有密钥走大模型，没有/失败则保留本地规则文案，source 如实标注 */
  async generateAiText(): Promise<void> {
    // 防重复：aboutToAppear 与 onPageShow 会各触发一次 refreshData，
    // 统计未变化时不重复发请求（实测可省掉一次真实网络调用）。
    const signature: string = `${this.todoCount}|${this.mentionCount}|${this.importantCount}|${this.todayItems.length}|${this.greeting}`;
    if (this.aiGenerating || signature === this.aiLastSignature) {
      return;
    }
    this.aiGenerating = true;
    this.aiLastSignature = signature;
    const stats: GreetingStats = {
      greetingWord: this.greeting,
      todoCount: this.todoCount,
      mentionCount: this.mentionCount,
      importantCount: this.importantCount,
      todayCount: this.todayItems.length,
      completedToday: this.countCompletedToday(),
      dueHint: this.dueHint
    };
    try {
      const result: AiTextResult = await this.aiGreeting.generateGreeting(stats);
      this.aiText = result.text;
      this.aiSource = result.source;
    } finally {
      this.aiGenerating = false;
    }
  }

  private countCompletedToday(): number {
    let done: number = 0;
    for (let i = 0; i < this.todayItems.length; i++) {
      if (this.todayItems[i].isCompleted) {
        done = done + 1;
      }
    }
    return done;
  }

  filterByTab(): void {
    if (this.categoryTabIndex === 0) {
      this.filteredItems = this.todayItems;
    } else if (this.categoryTabIndex === 1) {
      this.filteredItems = this.todayItems.filter((item: IntelligenceItem): boolean =>
        item.category === IntelligenceCategory.MENTION_ME
      );
    } else if (this.categoryTabIndex === 2) {
      this.filteredItems = this.todayItems.filter((item: IntelligenceItem): boolean =>
        item.hasAction
      );
    } else if (this.categoryTabIndex === 3) {
      this.filteredItems = this.todayItems.filter((item: IntelligenceItem): boolean =>
        item.category === IntelligenceCategory.IMPORTANT
      );
    } else {
      this.filteredItems = this.todayItems.filter((item: IntelligenceItem): boolean =>
        item.category === IntelligenceCategory.OTHER
      );
    }
  }

  async exportCSV(): Promise<void> {
    try {
      const items = await this.intelligenceDao.getAll();
      if (items.length === 0) {
        promptAction.showToast({ message: '暂无数据可导出' });
        return;
      }

      // BOM 保证 Excel 打开中文不乱码
      let csv = '\uFEFF时间,分类,应用,发送人,内容,是否完成\n';
      for (const item of items) {
        const time = DateUtils.formatTime(item.timestamp);
        const category = item.category === IntelligenceCategory.MENTION_ME ? '@我' :
                        item.category === IntelligenceCategory.TODO ? '待办' :
                        item.category === IntelligenceCategory.IMPORTANT ? '重要' : '其他';
        const completed = item.isCompleted ? '是' : '否';
        const content = item.summary.replace(/,/g, '，').replace(/\n/g, ' ');
        csv += `${time},${category},${item.appName},${item.sender},${content},${completed}\n`;
      }

      // 通过系统文件选择器真实落盘到用户 Download 目录
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [`Whisper Pro情报_${Date.now()}.csv`];
      const context = getContext(this) as common.UIAbilityContext;
      const documentPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await documentPicker.save(options);
      if (uris.length === 0) {
        promptAction.showToast({ message: '已取消导出' });
        return;
      }
      const file = await fileIo.open(uris[0],
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      await fileIo.write(file.fd, csv);
      await fileIo.close(file.fd);

      promptAction.showToast({ message: `已导出 ${items.length} 条情报到文件` });
    } catch (error) {
      promptAction.showToast({ message: '导出失败' });
      console.error('Export CSV failed: ' + String(error));
    }
  }

  /** 清空入口：先弹二次确认；用户取消时不删除任何数据 */
  private showClearConfirm(): void {
    if (this.isClearing) {
      return;
    }
    // V7 B3：统一危险操作确认弹窗（居中、取消在左、危险在右）
    showDangerConfirm(
      '清空所有数据',
      '将删除本机保存的全部情报、待办与通知记录，此操作不可恢复。是否继续？',
      '清空',
      () => {
        this.doClearAll();
      }
    );
  }

  /** 确认后执行：同一事务清空两表；页面层锁 + 服务层锁双重防连击 */
  private async doClearAll(): Promise<void> {
    if (this.isClearing) {
      return;
    }
    this.isClearing = true;
    try {
      promptAction.showToast({ message: '正在清空...' });
      await this.dataResetService.clearAllLocalData();
      await this.refreshData();
      promptAction.showToast({ message: '已清空所有数据' });
    } catch (error) {
      promptAction.showToast({ message: '清空失败，数据未被完整清除' });
      console.error('Clear data failed:', error);
    } finally {
      this.isClearing = false;
    }
  }

  /** 窄屏首页点击卡片 → 跳转条目详情（与 TodoPage.openDetail 同口径） */
  private openItemDetail(item: IntelligenceItem): void {
    router.pushUrl({
      url: 'pages/TodoDetail',
      params: {
        id: item.id,
        notificationId: item.notificationId
      }
    }).catch((error: Error) => {
      console.error('Open home item detail failed: ' + String(error));
      promptAction.showToast({ message: '打开详情失败，请重试' });
    });
  }

  async markItemCompleted(id: number): Promise<void> {
    // 本地乐观翻转：先把对应条目标为已完成，落库失败再回滚（对齐 TodoPage.toggleComplete）
    const applyLocal = (list: IntelligenceItem[], value: boolean): void => {
      for (const it of list) {
        if (it.id === id) {
          it.isCompleted = value;
        }
      }
    };
    applyLocal(this.todayItems, true);
    applyLocal(this.filteredItems, true);
    try {
      await this.intelligenceDao.markAsCompleted(id);
      await this.refreshData();
      // 跨页广播：事项 / 洞察页同步重查，避免列表陈旧
      notifyDataChanged();
      // 触觉反馈
      try {
        await this.vibrateFeedback();
      } catch (e) {
        // 忽略振动错误
      }
    } catch (error) {
      // 回滚本地翻转，保持界面与库一致
      applyLocal(this.todayItems, false);
      applyLocal(this.filteredItems, false);
      this.refreshData();
      console.error('Mark completed failed:', error);
      promptAction.showToast({
        message: '操作失败，请重试',
        duration: 2000
      });
    }
  }

  async vibrateFeedback(): Promise<void> {
    try {
      await vibrator.startVibration({
        type: 'time',
        duration: 30
      }, {
        id: 0,
        usage: 'physicalFeedback'
      });
    } catch (e) {
      console.error('Vibrate failed:', e);
    }
  }

  /**
   * C18（R17-B）：切换主题并立即全应用生效。
   * mode: 'system' | 'light' | 'dark'，持久化到 Preferences，重启后保持。
   */
  async setTheme(mode: string): Promise<void> {
    try {
      await this.settingsService.setThemeMode(mode);
      this.themeMode = mode;
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const appContext = ctx.getApplicationContext();
      if (mode === 'light') {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      } else if (mode === 'dark') {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      } else {
        appContext.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
      }
      // R22-FINAL：强制切换后立即同步 isDark/tone（onConfigurationUpdate 广播是异步的）
      this.refreshColorMode();
    } catch (error) {
      console.error('Set theme failed: ' + String(error));
      promptAction.showToast({ message: '主题切换失败' });
    }
  }

  /**
   * 手动注入：与自动通知共用同一条去重 -> 入库 -> 提炼链路。
   * 2.2.0 项5：一次粘贴多条消息时先拆条 → 进入预览确认（勾选/合并为一条/取消）；
   * 单条消息保持原行为，直接入库提炼。
   */
  async injectTestMessage(): Promise<void> {
    const text = this.injectText.trim();
    if (text.length === 0) {
      promptAction.showToast({ message: '请先粘贴一条群消息' });
      return;
    }
    if (this.lvActive) {
      return;
    }
    let parts: SplitMessage[] = [];
    try {
      parts = splitMessages(text);
    } catch (error) {
      parts = [];
    }
    if (parts.length >= 2) {
      const selected: boolean[] = [];
      for (let i = 0; i < parts.length; i++) {
        selected.push(true);
      }
      this.batchSelected = selected;
      this.batchMessages = parts;
      // V7：多条消息必须打开手动导入面板展示拆条预览与勾选，避免手机端只弹 toast 看不到预览
      this.showImportSheet = true;
      promptAction.showToast({ message: '识别到 ' + parts.length + ' 条消息，请确认后导入' });
      return;
    }
    const single: SplitMessage = parts.length === 1
      ? parts[0]
      : { sender: '', time: '', content: text };
    await this.ingestMessages([single]);
  }

  /** 2.2.0 项5：预览确认后批量入库（逐条独立 try/catch，单条失败不阻断整批） */
  async confirmBatchImport(): Promise<void> {
    if (this.lvActive) {
      return;
    }
    const picked: SplitMessage[] = [];
    for (let i = 0; i < this.batchMessages.length; i++) {
      if (i < this.batchSelected.length && this.batchSelected[i]) {
        picked.push(this.batchMessages[i]);
      }
    }
    if (picked.length === 0) {
      promptAction.showToast({ message: '请至少勾选一条消息' });
      return;
    }
    this.batchMessages = [];
    this.batchSelected = [];
    this.showImportSheet = false;
    await this.ingestMessages(picked);
  }

  /** 2.2.0 项5：放弃拆条，把整段原文一条消息导入 */
  async importAsSingle(): Promise<void> {
    const text = this.injectText.trim();
    if (text.length === 0 || this.lvActive) {
      return;
    }
    this.batchMessages = [];
    this.batchSelected = [];
    this.showImportSheet = false;
    await this.ingestMessages([{ sender: '', time: '', content: text }]);
  }

  /** 2.2.0 项5：预览中移除某一条 */
  private removeBatchAt(index: number): void {
    const nextMessages: SplitMessage[] = [];
    const nextSelected: boolean[] = [];
    for (let i = 0; i < this.batchMessages.length; i++) {
      if (i !== index) {
        nextMessages.push(this.batchMessages[i]);
        nextSelected.push(i < this.batchSelected.length ? this.batchSelected[i] : true);
      }
    }
    this.batchMessages = nextMessages;
    this.batchSelected = nextSelected;
  }

  private toggleBatchAt(index: number): void {
    const nextSelected: boolean[] = [];
    for (let i = 0; i < this.batchSelected.length; i++) {
      nextSelected.push(i === index ? !this.batchSelected[i] : this.batchSelected[i]);
    }
    this.batchSelected = nextSelected;
  }

  /** V7：已勾选拆条数（按钮文案随勾选动态变化，不写死） */
  private batchPickedCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.batchMessages.length; i++) {
      if (i < this.batchSelected.length && this.batchSelected[i]) {
        count = count + 1;
      }
    }
    return count;
  }

  /** 2.2.0 项4：小艺语音输入（端侧 ASR）→ 识别文本回填输入框 */
  async startVoiceInput(): Promise<void> {
    if (this.voiceListening) {
      this.voiceService.stop();
      this.voiceListening = false;
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (!ctx) {
      promptAction.showToast({ message: '无法获取上下文，请重试' });
      return;
    }
    this.voiceListening = true;
    const started: boolean = await this.voiceService.start(ctx,
      (text: string, isFinal: boolean): void => {
        if (text.length > 0) {
          this.injectText = text;
          ContinuationStateService.getInstance().setDraftText(text);
        }
        if (isFinal) {
          this.voiceListening = false;
        }
      },
      (state: string, message: string): void => {
        if (state === 'error') {
          this.voiceListening = false;
          promptAction.showToast({ message: '语音输入不可用：' + message });
        } else if (state === 'stopped') {
          this.voiceListening = false;
        }
      });
    if (!started) {
      this.voiceListening = false;
    } else {
      promptAction.showToast({ message: '正在听… 说完再点一次结束' });
    }
  }

  /** 2.2.0：统一入库链路（单条=原链路；多条=逐条入库并汇总反馈） */
  private async ingestMessages(messages: SplitMessage[]): Promise<void> {
    if (this.lvActive) {
      return;
    }
    // R21-LIVEVIEW：提炼开始 → 尝试起实况窗。
    // 起不来（模拟器 / 无权益 / 服务未开启）就静默降级为页面内进度条。
    // R22-FINAL 合规裁决：LV_SCENE1_PUSH_ENABLED 默认 false，走页内降级进度条。
    const lv = LiveViewService.getInstance();
    this.lvActive = true;
    this.lvProgress = 0;
    if (LV_SCENE1_PUSH_ENABLED) {
      const started: LiveViewState = await lv.startAiExtract();
      this.lvFallback = started.mode === 'fallback';
    } else {
      this.lvFallback = true;
    }
    const ticker: number = setInterval(() => {
      if (this.lvProgress < 92) {
        this.lvProgress = this.lvProgress + 8;
        if (!this.lvFallback) {
          lv.updateAiExtract(this.lvProgress);
        }
      }
    }, 100);

    // W5-FIX②b：导入前先记情报条数；提炼后若一条新记录都没产生，给出空态提示。
    const beforeCount: number = await this.intelligenceDao.countAll();
    // 2.3.0 收口（R11）：记录导入前的已有 id，导入后按差集找出本批全部新增条目
    const beforeIds: Set<number> = new Set<number>();
    try {
      const beforeItems: IntelligenceItem[] = await this.intelligenceDao.getAll();
      for (let i = 0; i < beforeItems.length; i++) {
        beforeIds.add(beforeItems[i].id);
      }
    } catch (snapError) {
      console.warn('Snapshot before-import ids failed: ' + String(snapError));
    }
    let failCount: number = 0;
    try {
      for (let i = 0; i < messages.length; i++) {
        const m: SplitMessage = messages[i];
        if (m.content.trim().length === 0) {
          continue;
        }
        try {
          const appName: string = m.sender.length > 0 ? ('手动输入·' + m.sender) : '手动输入';
          await this.notificationListener.ingestManual(m.content, appName, 'manual', m.sender);
        } catch (singleError) {
          failCount++;
          console.error('Ingest one failed: ' + String(singleError));
        }
      }
      this.injectText = '';
      await this.refreshData();
      this.lvProgress = 100;
      const afterCount: number = await this.intelligenceDao.countAll();
      const added: number = afterCount - beforeCount;

      // 2.2.0 项4：入库后静默共享给小艺建议（平台未登记时内部静默失败，不影响主链路）
      // 2.2.0 项10：带未来截止时间的新待办 → 自动发布系统代理提醒（失败静默，不阻断导入）
      try {
        const newest: IntelligenceItem | null = await this.intelligenceDao.getNewest();
        const hostCtx = this.getUIContext().getHostContext() as common.UIAbilityContext;
        if (hostCtx && newest !== null && added > 0) {
          this.insightShare.shareRecord(hostCtx, {
            id: newest.id,
            summary: newest.summary,
            category: newest.category.toString(),
            dueTime: newest.dueTime
          });
        }
        // 2.3.0 收口（R11）：本批新增的每一条「未完成且带截止时间」的 TODO 都挂提醒，
        // 不再只处理最新一条（批量粘贴多条含待办时之前的会漏挂）
        if (hostCtx && added > 0) {
          const afterItems: IntelligenceItem[] = await this.intelligenceDao.getAll();
          const reminded: Set<number> = new Set<number>();
          for (let i = 0; i < afterItems.length; i++) {
            const item: IntelligenceItem = afterItems[i];
            if (beforeIds.has(item.id) || reminded.has(item.id)) {
              continue;
            }
            reminded.add(item.id);
            if (item.hasAction && !item.isCompleted
              && item.dueTime.trim().length > 0) {
              const remindOp = await ReminderService.getInstance().scheduleForTodo(hostCtx, {
                todoId: item.id,
                title: item.actionItem.length > 0 ? item.actionItem : item.summary,
                dueTime: item.dueTime,
                location: item.location,
                summary: item.summary
              }, false);
              if (!remindOp.ok) {
                console.warn('Auto reminder skipped: ' + remindOp.message);
              }
            }
          }
        }
      } catch (postError) {
        console.warn('Post-ingest side effects skipped: ' + String(postError));
      }

      if (messages.length > 1) {
        let summaryMsg: string = '共 ' + messages.length + ' 条，新增入库 ' + added + ' 条';
        if (failCount > 0) {
          summaryMsg += '，' + failCount + ' 条失败';
        }
        promptAction.showToast({ message: summaryMsg });
      } else if (afterCount <= beforeCount) {
        // W5-FIX②b：规则链路未提炼出有效待办/情报时，不落空记录并明确空态。
        promptAction.showToast({ message: '未识别到可提炼的待办或情报，可换一段更完整的消息' });
      } else {
        // R23-PART3：按最新一条的 process_source 如实标注规则产物。
        const degraded: boolean = await this.isLastExtractionRuleBased();
        if (degraded) {
          promptAction.showToast({ message: '已按本地规则提炼' });
        } else {
          promptAction.showToast({ message: '已导入并提炼，可在下方列表查看' });
        }
      }
    } catch (error) {
      promptAction.showToast({ message: '导入失败，请重试' });
      console.error('Inject failed: ' + String(error));
    } finally {
      clearInterval(ticker);
      if (LV_SCENE1_PUSH_ENABLED) {
        await lv.stopAiExtract();
      }
      this.lvActive = false;
      this.lvFallback = false;
      this.lvProgress = 0;
    }
  }

  /** R23-PART3：最新一条情报是否为规则引擎产物（用于离线降级提示） */
  private async isLastExtractionRuleBased(): Promise<boolean> {
    try {
      const newest: IntelligenceItem | null = await this.intelligenceDao.getNewest();
      return newest !== null && newest.processSource === 'rule';
    } catch (error) {
      return false;
    }
  }

  shareItem(item: IntelligenceItem): void {
    try {
      const time = DateUtils.formatTime(item.timestamp);
      const category = item.category === IntelligenceCategory.MENTION_ME ? '@我' :
                      item.category === IntelligenceCategory.TODO ? '待办' :
                      item.category === IntelligenceCategory.IMPORTANT ? '重要' : '其他';
      
      const shareText = `📋 Whisper Pro\n` +
                        `━━━━━━━━━━━━━\n` +
                        `分类：${category}\n` +
                        `来源：${item.appName}${item.sender ? ' - ' + item.sender : ''}\n` +
                        `时间：${time}\n` +
                        `内容：${item.summary}\n` +
                        `━━━━━━━━━━━━━\n` +
                        `我用Whisper Pro管理群消息，不再错过重要信息！`;

      // 复制到剪贴板
      const pasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, shareText);
      const systemPasteboard = pasteboard.getSystemPasteboard();
      systemPasteboard.setData(pasteData);

      promptAction.showToast({
        message: '已复制到剪贴板',
        duration: 2000
      });
    } catch (error) {
      console.error('Share failed:', error);
      promptAction.showToast({
        message: '分享失败',
        duration: 2000
      });
    }
  }

  build() {
    // R17C：应用外壳改为 Navigation + Tabs。
    // 材质生效范围（鸿蒙 7 官方约束）：只有这里的 Navigation 标题栏
    // 与 barPosition = End 的底部悬浮 TabBar 属于白名单；普通卡片不在其内。
    // R17C-FINAL：外层 Stack 承载固定尺寸噪点纹理与滚动浮现的顶部阴影。
    Stack({ alignContent: Alignment.TopStart }) {
      Navigation(this.navStack) {
      // R21-DOCK-V3：彻底弃用系统 Tabs。
      // 实测 `barHeight(0)` 并不能阻止系统 TabBar 继续绘制 tab 项——
      // 屏幕最底部会出现 5 个被裁切的白色圆角块（截图 Z14 已证实）。
      // 改为按 currentTab 直接切换页面内容，底部导航完全由 buildDockBar() 自绘。
      if (this.isWide) {
        // R37：宽屏使用左侧主导航，释放底部空间并缩短跨页移动距离。
        Row({ space: 0 }) {
          WideNavigationRail({
            currentTab: this.currentTab,
            accent: this.tone.accent,
            onSelect: (index: number) => {
              this.currentTab = index;
              this.reloadTheme();
            }
          })
          this.splitHairline()
          Stack() {
            this.buildActivePage()
          }
          .layoutWeight(1)
          .height('100%')
          // R18 底部沉浸：视口延伸到系统手势条区域。
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        }
        .width('100%')
        .height('100%')
      } else {
        // R39-DOCK-OFFICIAL：底部导航从「自绘 Dock」换成官方悬浮页签。
        //
        // 关键原因（R21 自绘方案拿不到沉浸光感的原因）：
        // ArkUI 的 systemMaterial 只在白名单区域内生效——Navigation 标题栏，
        // 或横向 Tabs 中 barPosition = BarPosition.End 的底部 TabBar。
        // R21 那套 Row + backgroundBlurStyle 画在 Stack 里，属于普通区域，
        // 只能自己调毛玻璃参数，永远贴不出官方那层折射/流光/弹性反馈。
        // 所以这里必须把内容装回真正的 Tabs，让系统来画这块背板。
        Tabs({ barPosition: BarPosition.End, index: this.currentTab }) {
          TabContent() {
            this.buildHomePage()
          }
          .tabBar(this.dockTabItem('首页', $r('sys.symbol.house'), $r('sys.symbol.house_fill'), 0))

          TabContent() {
            this.buildItemsTab()
          }
          .tabBar(this.dockTabItem('事项', $r('sys.symbol.checkmark_clipboard'), $r('sys.symbol.checkmark_clipboard_fill'), 1))

          TabContent() {
            this.buildInsightsTab()
          }
          .tabBar(this.dockTabItem('洞察', $r('sys.symbol.square_grid_2x2'), $r('sys.symbol.square_fill_grid_2x2'), 2))

          TabContent() {
            this.buildChatTab()
          }
          .tabBar(this.dockTabItem('AI 助理', $r('sys.symbol.message'), $r('sys.symbol.message_fill'), 3))

          TabContent() {
            this.buildProfileTab()
          }
          .tabBar(this.dockTabItem('我的', $r('sys.symbol.person'), $r('sys.symbol.person_fill'), 4))
        }
        // 悬浮样式的三个前置条件，缺一不生效：barOverlap / vertical / barPosition
        .barOverlap(true)
        .vertical(false)
        .barPosition(BarPosition.End)
        .barMode(BarMode.Fixed)
        // 关掉左右滑动切页：本 App 一直是点按切页，横滑会和列表横滑手势打架
        .scrollable(false)
        .animationDuration(0)
        .barFloatingStyle({
          // 2.2.0 Dock 全功能材质：官方 FloatingTabBarStyle 全量参数（不做残血版）
          // 断点宽度：小屏自适应撑满留白，中/大屏收成胶囊（0/未设 = 跟随默认）
          barWidth: { mediumBarWidth: 560, largeBarWidth: 720 },
          barSideMargin: 24,
          // 底距沿用 R25 的实测避让值（安全区 + 12vp），不再写死 24
          barBottomMargin: this.dockBottom(),
          // 宽屏/折叠屏展开时，胶囊跟随握持手靠左或靠右
          adaptToHandedness: true,
          // 悬浮样式默认会在胶囊上方叠一条 #CCF1F3F5 的纵向渐隐蒙层。
          // R29 已经因为同样的色差删过自绘渐隐遮罩，这里直接置透明，避免色带回归。
          maskColor: Color.Transparent,
          maskHeight: 120,
          // 背板材质：官方沉浸光感。THIN = 通透玻璃，能看见底下内容透上来。
          // 全功能参数：材质赋色（低 alpha 主题紫，纯不透明会遮挡滤镜故必须带透明）+
          // 阴影 + 交互 + 光感反馈跟随主题强调色（高/中算力可见，低算力自动降级）。
          // colorInvert 保持 false：图标/文字走手动双态资源对，硬编码白色不参与自动反色。
          // 2.3.0 收口（R9）：运行时探测通过才挂官方沉浸材质，否则 systemMaterial 不传，
          // 由下方 .barBackgroundColor 主题卡片实色兜底。
          // V7 B0：Dock 结构冻结，只把写死的紫色 materialColor 改为随当前主题 accent 取色。
          systemMaterial: this.materialAvailable ? new uiMaterial.ImmersiveMaterial({
            style: uiMaterial.ImmersiveStyle.THIN,
            materialColor: (this.isDark ? '#26' : '#1A') + this.tone.accent.substring(1),
            colorInvert: false,
            applyShadow: true,
            interactive: true,
            lightEffect: { color: this.tone.accent }
          }) : undefined
        })
        // 2.3.0 收口（R9）实色兜底：材质不可用时 Dock 背板用主题卡片色，保证可读性；可用时透明交给材质渲染
        .barBackgroundColor(this.materialAvailable ? Color.Transparent : $r('app.color.color_bg_card'))
        .onChange((index: number) => {
          if (this.currentTab !== index) {
            this.currentTab = index;
            // R21-COLOR-FIX：切页时重读主题，保证「我的」里改完配色后 Dock 同步变
            this.reloadTheme();
          }
        })
        .width('100%')
        .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      }
    }
    // R38：隐藏主壳标题栏。用户反馈五个 Tab 顶部"页面名+副标题"一行观感差；
    // 页面定位改由导航轨/Dock 选中态承担。路由推送的子页面有自己的标题栏，不受影响。
    // navStack 全仓无 pushPath（详情全部走路由），隐藏标题栏无返回键副作用。
    .hideTitleBar(true)
    .hideBackButton(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .backgroundColor($r('app.color.color_bg_page'))
    .width('100%')
    .height('100%')
    // R21-TOPBAR：只让内容向下延伸到手势条，不再向上伸到状态栏。
    // 原来 TOP 也展开，列表上滑时画报卡的「晚上好 · 11月16日」「AI 简报」会钻到
    // 状态栏的时间/电量下面，看起来像被切掉一半。
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])

      // 微纹理：128x128 固定尺寸平铺，禁止拉伸；透明度 0.04 消除塑料感。
      // 2.2.0：深色档降到 0.02，避免灰噪点叠加在紫黑底上放大"抹布感"。
      Image($r('app.media.grain'))
        .width('100%')
        .height('100%')
        .objectRepeat(ImageRepeat.XY)
        .opacity(this.isDark ? 0.02 : 0.04)
        .hitTestBehavior(HitTestMode.Transparent)

      // R20 缺口三：剪贴板浮动提示卡（悬浮于底部胶囊之上，不遮挡输入区）
      // R20-CLIPBOARD-SENSE-001：仅在首页展示——卡片动作是「回填到首页输入框并提炼」，
      // 出现在待办/历史/我的页会指错目标（实测在待办页弹出会造成误操作预期）。
      if (this.clipVisible && this.currentTab === 0) {
        this.buildClipboardTip()
      }

      // 应用锁遮罩：置顶覆盖，吃掉下层交互（按钮自身可点）
      if (this.lockVisible) {
        this.buildLockOverlay()
      }

      // R29-BUGFIX：移除底部渐隐遮罩。
      // 原因：遮罩终点色固定为 color_bg_page(#F4F7F4)，而洞察/我的/历史等页
      // 根容器用 color_surface_glass(#F2FFFFFF)，两者色差在底部形成贯穿全宽的
      // 浅色色带（用户截图 Bug）。内容避让已由各页 contentEndOffset 保证，
      // Dock 自带玻璃底，无需额外渐变收边。

      // R39-DOCK-OFFICIAL：这里原先压着一层自绘 Dock（Column + buildDockBar）。
      // 现在底部导航由 Tabs 的悬浮 TabBar 自己画，这层覆盖物必须整体删除——
      // 留着会变成「系统胶囊 + 自绘胶囊」两层叠在一起，而且自绘层还会抢点击。

      // R18-BOUNDARY-FIX-001：删除原「滚动浮现的顶部分层阴影」。
      // 该层是压在标题栏之上的一道 80vp 渐隐遮罩，滚动时会在状态栏下方形成一条
      // 可见的水平明暗边界，正是用户指出的"截断线/遮罩感"来源之一。
      // 标题栏自身已由 color_titlebar_glass + backgroundBlurStyle 提供层次，无需额外遮罩。
    }
    .width('100%')
    .height('100%')
  }

  /**
   * R20-CLIPBOARD-SENSE-001：剪贴板浮动提示卡（玻璃拟态）。
   * 悬浮在底部 Dock 胶囊之上（20vp 间距），切前台时上滑 28vp + 淡入；
   * 视觉与首页卡片同源：半透明玻璃底 + 1px 高光描边 + 顶部折射亮带 + 大圆角轻阴影。
   */
  @Builder
  buildClipboardTip() {
    // R21-STEP1 视觉修正：旧卡片是两行布局（~110vp 高）+ 距底 100vp，
    // 视觉上悬在下半屏中部、压住下面的内容卡，既不像 toast 也不像弹窗。
    // 现在改为**贴 Dock 的单行吐司**：距 Dock 上沿 12vp、与 Dock 同为 24vp 侧边距、
    // 高度由内容决定（约 56~60vp），三态只换措辞与右侧动作，不换版式。
    Column() {
      Row({ space: 10 }) {
        // R37：Emoji 图标收口为系统符号（D-005），主题色随深色资源对自动反转
        SymbolGlyph($r('sys.symbol.doc_plaintext'))
          .fontSize(16)
          .fontColor([$r('app.color.color_text_secondary')])
          .width(32)
          .height(32)
          .borderRadius(10)
          // R21-DARKMODE：isDark 双值写死色改资源对
          .backgroundColor($r('app.color.color_icon_chip_bg'))

        Column({ space: 2 }) {
          Text(this.clipMode === 'detected' ? '检测到剪贴板新内容'
            : (this.clipMode === 'ready' ? '检测到剪贴板内容' : '复制了消息？'))
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(13.5)
            .fontWeight(Weight.TITLE)
            .fontColor($r('app.color.color_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Text(this.clipStatus.length > 0
            ? this.clipStatus
            : (this.clipMode === 'detected'
              ? (this.clipText.length > 24 ? (this.clipText.substring(0, 24) + '…') : this.clipText)
              : '点「粘贴」，按本地规则提炼成待办'))
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11.5)
            .fontColor($r('app.color.color_text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('忽略')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .padding({ left: 6, right: 6, top: 6, bottom: 6 })
          .onClick(() => {
            this.dismissClipboard();
          })

        if (this.clipMode === 'detected') {
          Text('提炼')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(13)
            .fontWeight(Weight.TITLE)
            // R21-DARKMODE：反色按钮的字/底改走资源对（深色下浅底深字，保证对比）
            .fontColor($r('app.color.color_btn_invert_text'))
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.color_btn_invert_bg'))
            .borderRadius(Radius.CAPSULE)
            .onClick(() => {
              this.consumeClipboard();
            })
        } else {
          // 官方粘贴安全控件：点按后系统授予一次性读取权限（无需声明 READ_PASTEBOARD）
          PasteButton({
            icon: PasteIconStyle.LINES,
            text: PasteDescription.PASTE,
            buttonType: ButtonType.Capsule
          })
            .fontSize(13)
            .height(32)
            .padding({ left: 14, right: 14 })
            .onClick((event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.clipStatus = '';
                this.readAfterPasteAuth();
              } else {
                this.clipStatus = '未获得剪贴板授权';
              }
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .backgroundColor($r('app.color.color_surface_glass'))
      .backgroundBlurStyle(BlurStyle.Thin, { policy: BlurStyleActivePolicy.ALWAYS_ACTIVE })
      .border({ width: 1, color: $r('app.color.color_border_glass') })
      .borderRadius(22)
      .shadow(ShadowToken.raised.far)
      .transition(TransitionEffect.OPACITY
        .combine(TransitionEffect.translate({ y: 24 }))
        .animation({ duration: 240, curve: Curve.Friction }))
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    // 贴 Dock：Dock 底距 + 胶囊高 + 12（呼吸位）
    .padding({ left: Layout.TAB_BAR_SIDE_MARGIN, right: Layout.TAB_BAR_SIDE_MARGIN,
      bottom: this.dockBottom() + Layout.TAB_BAR_HEIGHT + 12 })
    .hitTestBehavior(HitTestMode.Transparent)
  }


  /** R23-IA「事项」主 Tab：ItemsPage 分段容器（待办|历史流水），日历为页内视图切换 */
  @Builder
  buildItemsTab() {
    ItemsPage({ wide: this.isWide, themeAccent: this.tone.accent })
      .width('100%')
      .height('100%')
  }

  /** 洞察主 Tab：InsightsPage 已改为无 Navigation / 无 Scroll 的 List 主体 */
  @Builder
  buildInsightsTab() {
    InsightsPage()
      .width('100%')
      .height('100%')
  }

  /** 我的主 Tab：ProfilePage（账号/安全/个性化/关于） */
  @Builder
  buildProfileTab() {
    ProfilePage()
      .width('100%')
      .height('100%')
  }

  /** R23-IA「AI 助理」主 Tab：ChatPage（embedded 隐藏返回行，本地会话/检索/兜底回答） */
  @Builder
  buildChatTab() {
    ChatPage({ embedded: true, themeAccent: this.tone.accent })
      .width('100%')
      .height('100%')
  }



  /** R39：按当前 Tab 取页面内容（宽屏左侧导航轨复用同一套页面） */
  @Builder
  buildActivePage() {
    if (this.currentTab === 0) {
      this.buildHomePage()
    } else if (this.currentTab === 1) {
      this.buildItemsTab()
    } else if (this.currentTab === 2) {
      this.buildInsightsTab()
    } else if (this.currentTab === 3) {
      this.buildChatTab()
    } else {
      this.buildProfileTab()
    }
  }

  /** 应用锁全屏遮罩：scrim + 360vp 居中卡片（2.3.3 收口；V7 B0 去衬线）；含退出应用逃生路 */
  @Builder
  buildLockOverlay() {
    Column() {
      Column({ space: 14 }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(52)
            .height(52)
            .fill($r('app.color.color_icon_chip_bg'))
          SymbolGlyph($r('sys.symbol.lock_fill'))
            .fontSize(24)
            .fontColor([this.tone.accent])
        }
        .width(52)
        .height(52)

        Text('应用锁')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
        Text(this.lockMode === LOCK_MODE_PASSWORD
          ? '请输入应用锁密码'
          : (this.lockMode === LOCK_MODE_SYSTEM
            ? '请验证指纹或面容以继续'
            : '模拟验证（当前设备无生物识别硬件）'))
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontColor($r('app.color.color_text_secondary'))
          .textAlign(TextAlign.Center)
        if (this.lockStatus.length > 0) {
          Text(this.lockStatus)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(12)
            .fontColor($r('app.color.color_text_tertiary'))
            .textAlign(TextAlign.Center)
            .width('100%')
        }

        if (this.lockMode === LOCK_MODE_PASSWORD) {
          TextInput({ text: this.lockPwd, placeholder: '4–6 位数字密码' })
            .type(InputType.Password)
            .maxLength(6)
            .width('100%')
            .height(48)
            .fontSize(16)
            .fontFamily(Typography.SANS_FAMILY)
            .textAlign(TextAlign.Center)
            .borderRadius(Radius.BUTTON)
            .backgroundColor($r('app.color.color_input_bg'))
            .fontColor($r('app.color.color_text_primary'))
            .placeholderColor($r('app.color.color_text_tertiary'))
            .caretColor(this.tone.accent)
            .onChange((value: string) => {
              this.lockPwd = value;
              this.lockPwdError = '';
            })
            .onSubmit(() => {
              this.submitPassword();
            })
          if (this.lockPwdError.length > 0) {
            Text(this.lockPwdError)
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(12)
              .fontColor($r('app.color.color_danger'))
              .textAlign(TextAlign.Center)
              .width('100%')
          }
          AppButton({
            label: this.lockBusy ? '验证中…' : '解锁',
            variant: 'primary',
            btnSize: 'lg',
            fullWidth: true,
            busy: this.lockBusy,
            isEnabled: !this.lockBusy,
            accentColor: this.tone.accent,
            accentSoftColor: this.tone.accentSoft,
            onTap: () => {
              this.submitPassword();
            }
          })
        } else if (this.lockMode === LOCK_MODE_SIMULATED) {
          AppButton({
            label: '模拟验证通过',
            variant: 'primary',
            btnSize: 'lg',
            fullWidth: true,
            accentColor: this.tone.accent,
            accentSoftColor: this.tone.accentSoft,
            onTap: () => {
              this.simulatedPass();
            }
          })
        } else {
          AppButton({
            label: this.lockBusy ? '验证中…' : '重新验证',
            variant: 'primary',
            btnSize: 'lg',
            fullWidth: true,
            busy: this.lockBusy,
            isEnabled: !this.lockBusy,
            accentColor: this.tone.accent,
            accentSoftColor: this.tone.accentSoft,
            onTap: () => {
              this.runSystemAuth();
            }
          })
          if (this.hasAppPassword) {
            AppButton({
              label: '使用密码解锁',
              variant: 'secondary',
              btnSize: 'lg',
              fullWidth: true,
              accentColor: this.tone.accent,
              accentSoftColor: this.tone.accentSoft,
              onTap: () => {
                this.usePasswordUnlock();
              }
            })
          }
        }

        // 逃生路：任何模式下都必须能离开，绝不再出现「点了没反应」的假取消
        AppButton({
          label: '退出应用',
          variant: 'text',
          fullWidth: true,
          accentColor: this.tone.accent,
          accentSoftColor: this.tone.accentSoft,
          onTap: () => {
            this.exitApp();
          }
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: 360 })
      .padding(24)
      .backgroundColor($r('app.color.color_bg_card'))
      .borderRadius(Radius.CARD)
      .shadow(ShadowToken.modal.near)
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 24, right: 24 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.color_scrim'))
    .hitTestBehavior(HitTestMode.Default)
  }

  /**
   * R39-DOCK-OFFICIAL：官方悬浮 TabBar 的单个页签。
   *
   * 与 R21 自绘格子的两点区别（都是上一版踩过的坑）：
   *   ① 外层必须是 '100%' 的居中容器，内层才是固定尺寸的选中胶囊。
   *      TabBar 的 item 布局盒由系统决定（悬浮态高 56vp，比可见胶囊高），
   *      直接给固定高度会让色块在盒内偏上、看起来"飘出"胶囊。
   *   ② 不再挂 onClick：TabBar 的点击由 Tabs 自己处理并回调 onChange，
   *      自己再加一层会和系统切换重复触发。
   */
  @Builder
  dockTabItem(title: string, icon: Resource, iconActive: Resource, index: number) {
    Column() {
      Column({ space: 2 }) {
        SymbolGlyph(this.currentTab === index ? iconActive : icon)
          .fontSize(22)
          // R21-DARKMODE：未选中灰走资源对（dark 档调亮），不写死色值
          .fontColor([this.currentTab === index ? Color.White : $r('app.color.color_dock_inactive')])
        Text(title)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontWeight(this.currentTab === index ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.currentTab === index ? Color.White : $r('app.color.color_dock_inactive'))
      }
      .width(60)
      .height(44)
      .justifyContent(FlexAlign.Center)
      // 选中态仍用主题强调色实心胶囊：材质背板由系统画，选中块由我们画，
      // 二者叠加就是 HDS 那套「玻璃板上浮一颗彩色药丸」的观感。
      .backgroundColor(this.currentTab === index ? this.tone.accent : Color.Transparent)
      .borderRadius(22)
      .animation({ duration: 200, curve: Curve.Friction })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }


  /**
   * 首页。R21-STEP1：整页改为单一纵向 List。
   *
   * 旧实现是 Refresh > Scroll > Column：滚动体不是 List，与「全 App 统一骨架」不符；
   * 末尾缓冲只有 100vp（SCROLL_END_CLEARANCE），在 expandSafeArea(BOTTOM) 把视口
   * 延伸到手势条之后仍不够，最后一张卡会被悬浮 Dock 压住。
   * 现在画报 / 导入卡 / 简报 / 洞察入口 / AI 建议 / 分类行 / 情报卡全部是 ListItem，
   * 底部用 contentEndOffset 留 120vp（不是 padding：padding 会把滚动内容裁在内沿形成硬切边）。
   */
  @Builder
  /** R28 首页平板双栏：左列表右详情，窄屏保持原单栏 */
  buildHomePage() {
    if (this.isWide) {
      // R33：1:2 比例——左栏 Master 占 1/3，右栏 Detail 占 2/3
      Row({ space: 0 }) {
        // ——— 左栏（layoutWeight 1）：紧凑概览 + 分类 + 情报流 ———
        Column() {
          this.homeSidebar()
        }
        .layoutWeight(1)
        .height('100%')
        .backgroundColor($r('app.color.color_bg_page'))
        .padding({ left: Layout.SPLIT_SIDEBAR_PADDING, right: Layout.SPLIT_SIDEBAR_PADDING })

        // R36：极淡发丝分割线（0.5vp + 5% 黑）。
        // 不再用 Divider 组件：vertical Divider 的默认高度受父容器 alignItems 影响，
        // 且默认 strokeWidth=1 会让"线"比容器更宽、在不同密度屏上画出深浅不一的竖条
        // （用户反馈的"图1中间神秘竖线"）。改用空白 Column 明确指定宽高，只留 1px。
        this.splitHairline()

        // ——— 右栏（layoutWeight 2）：选中详情 / 空状态 ———
        Column() {
          if (this.homeSelectedId > 0) {
            // R36：顶部安全区改由 TodoDetail 内部首项承担（见 TodoDetail.topInset），
            // 原因：右栏塞的是嵌套 Navigation，外层 spacer 在嵌套容器测量异常时会被吃掉，
            // 表现为标题（AI 提炼 / 任务名）被 Navigation 标题栏裁掉。放进滚动内容里
            // 与全 App 其它页的 CONTENT_TOP_INSET 口径一致，永不裁切。
            TodoDetail({
              embedded: true,
              taskId: this.homeSelectedId,
              topInset: this.splitTopInset()
            })
              .layoutWeight(1)
              .width('100%')
          } else {
            Column() {
              Row().width('100%').height(this.splitTopInset())
              EmptyState({
                icon: $r('sys.symbol.square_grid_2x2'),
                title: '选择左侧任意条目',
                subtitle: '选择左侧条目后，详情会显示在这里'
              })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
        }
        .layoutWeight(2)
        .height('100%')
        .backgroundColor($r('app.color.color_bg_card'))
        .padding({ left: Layout.SPLIT_CONTENT_PADDING, right: Layout.SPLIT_CONTENT_PADDING })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.color_bg_page'))
    } else {
      this.buildHomeSingleColumn()
    }
  }

  /**
   * R36：分栏右栏顶部安全区（vp）。
   *
   * 取「标题栏高度」与「系统状态栏避让 + 8vp 呼吸位」的较大值：
   * 竖屏平板状态栏约 24~32vp，Navigation Mini 标题栏约 65~68vp，
   * 取 max 保证任何形态下标题都不会被压到标题栏下面。
   */
  private splitTopInset(): number {
    return Math.max(Layout.CONTENT_TOP_GAP, Math.round(this.topInset) + 8);
  }

  /**
   * R36：双栏发丝分割线。
   * 明确给定 0.5vp × 100%，不依赖 Divider 的默认尺寸推导——
   * 这是"神秘竖线"的根因（Divider 垂直态默认 strokeWidth 1vp，
   * 在 3x 屏上渲染成 3 个物理像素的深灰竖条，视觉上比卡片还抢眼）。
   */
  @Builder
  splitHairline() {
    Column()
      .width(0.5)
      .height('100%')
      .backgroundColor($r('app.color.color_card_hairline'))
  }

  /** R28 首页左栏：紧凑概览 + 分类栏 + 情报流（每项可选中） */
  @Builder
  homeSidebar() {
    Column() {
      List({ space: Layout.SPLIT_LIST_GAP }) {
        ListItem() {
          // R38：标题栏已隐藏，只留状态栏下呼吸位
          Row().width('100%').height(Layout.CONTENT_TOP_GAP)
        }
        // R32：AI 导语——问候 + 日期 + AI 简报（暖色留白风格）
        ListItem() {
          this.buildSidebarGreeting()
        }
        // R36：恢复「手动导入群消息」入口（R33 重排时被误删）。
        // 位置：AI 导语下方、统计卡片上方——用户扫完"今天该做什么"，
        // 下一步动作就是"把新消息喂进来"，动线最短。
        ListItem() {
          this.buildImportEntry()
        }
        // 紧凑概览：一行统计
        ListItem() {
          this.compactOverview()
        }
        ListItem() {
          this.buildCategoryBar()
        }
        if (this.isLoading && this.filteredItems.length === 0) {
          ListItem() {
            this.buildFeedSkeleton()
          }
        } else if (this.filteredItems.length === 0) {
          ListItem() {
            this.buildFeedEmpty()
          }
        } else {
          ForEach(this.filteredItems, (item: IntelligenceItem) => {
            ListItem() {
              Row({ space: 0 }) {
                Column() {
                  IntelligenceCard({
                    item: item,
                    onComplete: (id: number) => {
                      this.markItemCompleted(id);
                    },
                    onShare: (it: IntelligenceItem) => {
                      this.shareItem(it);
                    },
                    onSelect: (it: IntelligenceItem) => {
                      this.homeSelectedId = it.id;
                    }
                  })
                }
                .layoutWeight(1)
              }
              .width('100%')
              .borderRadius(10)
              // R30：选中态左边框指示条（替代 height('100%') 指示条，避免撑满全屏）
              .borderWidth({ left: (this.homeSelectedId === item.id) ? 3 : 0 })
              .borderColor({ left: (this.homeSelectedId === item.id) ? this.tone.accent : Color.Transparent })
              .backgroundColor(this.homeSelectedId === item.id
                ? $r('app.color.color_bg_card')
                : Color.Transparent)
              .onClick(() => {
                this.homeSelectedId = item.id;
              })
            }
          }, (item: IntelligenceItem): string =>
            item.id.toString() + '_' + item.isCompleted.toString() + '_' + item.summary)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(false)
      .contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + this.bottomInset)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
    .width('100%')
    .height('100%')
  }
  /** R32 首页左栏 AI 导语：问候 + 日期 + AI 简报（Hearthly 留白风格） */
  @Builder
  buildSidebarGreeting() {
    Column({ space: 6 }) {
      Text(this.greeting + ' · ' + this.dateLabel)
        .fontFamily(Typography.FAMILY)
        .fontSize(15)
        .fontWeight(Weight.TITLE)
        .fontColor($r('app.color.color_text_primary'))
        .width('100%')
      Text(this.aiText.length > 0 ? this.aiText : '繁乱群言，化作本地低语')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor($r('app.color.color_text_secondary'))
        .lineHeight(18)
        .width('100%')
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 4, bottom: 8 })
    .alignItems(HorizontalAlign.Start)
  }

  /**
   * R36：手动导入群消息入口（左栏顶部，AI 导语下方 / 统计卡片上方）。
   *
   * 交互重构：不再用「光秃秃一个 TextInput 占位置」——
   * 整块暖沙虚线卡可点，拉起半模态面板（bindSheet），面板里才是 TextArea + 确认提炼。
   * 这样左栏首屏留给"今天要做什么"，导入是一个明确的动作而不是一块常驻输入框。
   */
  @Builder
  buildImportEntry() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.plus'))
        .fontSize(15)
        .fontColor([this.tone.accent])
      Text(this.importEntryLabel())
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(13.5)
        .fontWeight(Weight.TITLE)
        .fontColor(this.tone.accent)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 12, bottom: 12, left: 12, right: 12 })
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor($r('app.color.color_card_sand'))
    .borderRadius(Radius.BUTTON)
    // 虚线框：暗示"这里是一个可以点开的入口"，不是输入框本身
    .border({ width: 1, color: this.tone.accent, style: BorderStyle.Dashed })
    .onClick(() => {
      this.showImportSheet = true;
    })
    .bindSheet(this.showImportSheet, this.importSheet(), {
      // FIT_CONTENT：面板高度贴合内容。用 MEDIUM 会在平板上拉成近全屏，
      // 按钮下方留一大片空白（R36 实测 h5），观感像"内容没加载完"。
      height: SheetSize.FIT_CONTENT,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.color_bg_card'),
      // V2 无 $$ 双向绑定：面板被下滑关闭时同步复位状态，避免下次点不开
      onDisappear: () => {
        this.showImportSheet = false;
      }
    })
  }

  /** 入口文案：有草稿时提示"继续导入"，避免用户以为内容丢了 */
  private importEntryLabel(): string {
    const n: number = this.injectText.trim().length;
    return n > 0 ? ('继续导入草稿（' + n + ' 字）') : '手动导入群消息';
  }

  /** R36：手动导入半模态面板（TextArea + 确认提炼） */
  @Builder
  importSheet() {
    Column({ space: 14 }) {
      Row() {
        Text('手动导入群消息')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(18)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
        Blank()
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([$r('app.color.color_text_tertiary')])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .onClick(() => {
          this.showImportSheet = false;
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('把群里的整段消息粘进来，按本地规则提炼出待办、截止时间、地点和人名。一次粘贴多条（聊天记录/每行一条）会自动拆条预览。')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(12)
        .fontColor($r('app.color.color_text_tertiary'))
        .width('100%')
        .lineHeight(18)

      TextArea({
        text: this.injectText,
        placeholder: '例如：@我 明天下午3点前请提交报名表，地点在第一会议室'
      })
        .width('100%')
        .height(132)
        .fontSize(14)
        .fontFamily(Typography.SANS_FAMILY)
        .fontColor($r('app.color.color_text_primary'))
        .placeholderColor($r('app.color.color_text_tertiary'))
        .backgroundColor($r('app.color.color_input_bg'))
        .borderRadius(Radius.BUTTON)
        .padding(12)
        // 默认光标是系统蓝——这里必须显式绑定主题色（系统蓝清洗项之一）
        .caretColor(this.tone.accent)
        .onChange((value: string) => {
          this.injectText = value;
          ContinuationStateService.getInstance().setDraftText(value);
          // 手动修改输入内容后，旧的多条预览作废，需重新点确认提炼
          if (this.batchMessages.length > 0) {
            this.batchMessages = [];
            this.batchSelected = [];
          }
        })

      // 2.2.0 项4：小艺语音输入（端侧 ASR）+ 项9：记录方式入口（2.3.3 符号收口）
      Row({ space: 10 }) {
        Row({ space: 6 }) {
          SymbolGlyph(this.voiceListening ? $r('sys.symbol.mic_fill') : $r('sys.symbol.mic'))
            .fontSize(14)
            .fontColor([this.voiceListening ? Color.White : this.tone.accent])
          Text(this.voiceListening ? '停止语音' : '语音输入')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(13)
            .fontWeight(Weight.TITLE)
            .fontColor(this.voiceListening ? Color.White : this.tone.accent)
        }
        .justifyContent(FlexAlign.Center)
        .layoutWeight(1)
        .height(40)
        .backgroundColor(this.voiceListening ? this.tone.accent : this.tone.accentSoft)
        .borderRadius(Radius.BUTTON)
        .onClick(() => {
          this.startVoiceInput();
        })
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.square_grid_2x2'))
            .fontSize(14)
            .fontColor([$r('app.color.color_text_secondary')])
          Text('更多记录方式')
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(13)
            .fontColor($r('app.color.color_text_secondary'))
        }
        .justifyContent(FlexAlign.Center)
        .layoutWeight(1)
        .height(40)
        .backgroundColor($r('app.color.color_card_sand'))
        .borderRadius(Radius.BUTTON)
        .onClick(() => {
          this.showImportSheet = false;
          this.showTriggerSheet = true;
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 2.2.0 项5：多条消息预览（勾选/移除/合并为一条）
      if (this.batchMessages.length > 0) {
        Column({ space: 8 }) {
          Row() {
            Text('识别到 ' + this.batchMessages.length + ' 条消息')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(13)
              .fontWeight(Weight.TITLE)
              .fontColor($r('app.color.color_text_primary'))
            Blank()
            Text('取消')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(12)
              .fontColor($r('app.color.color_text_secondary'))
              .padding(4)
              .onClick(() => {
                this.batchMessages = [];
                this.batchSelected = [];
              })
          }
          .width('100%')

          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.batchMessages, (msg: SplitMessage, idx: number) => {
                Row({ space: 10 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    if (idx < this.batchSelected.length && this.batchSelected[idx]) {
                      SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                        .fontSize(20)
                        .fontColor([this.tone.accent])
                    } else {
                      Circle()
                        .width(20)
                        .height(20)
                        .fill(Color.Transparent)
                        .stroke($r('app.color.color_stroke'))
                        .strokeWidth(1.5)
                    }
                  }
                  .width(36)
                  .height(36)
                  .onClick(() => {
                    this.toggleBatchAt(idx);
                  })
                  Column({ space: 2 }) {
                    Text(msg.content)
                      .fontFamily(Typography.SANS_FAMILY)
                      .fontSize(13)
                      .fontColor($r('app.color.color_text_primary'))
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    if (msg.sender.length > 0 || msg.time.length > 0) {
                      Text((msg.sender.length > 0 ? msg.sender : '未知') + (msg.time.length > 0 ? ' · ' + msg.time : ''))
                        .fontFamily(Typography.SANS_FAMILY)
                        .fontSize(11)
                        .fontColor($r('app.color.color_text_tertiary'))
                        .width('100%')
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.xmark'))
                      .fontSize(13)
                      .fontColor([$r('app.color.color_text_tertiary')])
                  }
                  .width(32)
                  .height(32)
                  .onClick(() => {
                    this.removeBatchAt(idx);
                  })
                }
                .width('100%')
                .padding(10)
                .backgroundColor($r('app.color.color_input_bg'))
                .borderRadius(10)
              }, (msg: SplitMessage, idx: number): string => idx.toString() + '_' + msg.content)
            }
            .width('100%')
          }
          .width('100%')
          .height(190)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.None)
        }
        .width('100%')
        .padding(10)
        .backgroundColor($r('app.color.color_card_sand'))
        .borderRadius(12)
      }

      Row({ space: 12 }) {
        Text(this.batchMessages.length > 0 ? '合并为一条' : '取消')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontColor($r('app.color.color_text_secondary'))
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('app.color.color_card_sand'))
          .borderRadius(Radius.BUTTON)
          .onClick(() => {
            if (this.batchMessages.length > 0) {
              this.importAsSingle();
            } else {
              this.showImportSheet = false;
            }
          })
        Text(this.lvActive ? '提炼中…' : (this.batchMessages.length > 0
          ? ('导入所选 ' + this.batchPickedCount().toString() + ' 条')
          : '确认提炼'))
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(14)
          .fontWeight(Weight.TITLE)
          .fontColor(Color.White)
          .textAlign(TextAlign.Center)
          .layoutWeight(2)
          .height(44)
          .backgroundColor(this.tone.accent)
          .borderRadius(Radius.BUTTON)
          .onClick(() => {
            if (this.lvActive) {
              return;
            }
            if (this.batchMessages.length > 0) {
              this.confirmBatchImport();
              return;
            }
            this.showImportSheet = false;
            this.injectTestMessage();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: 20 })
    .alignItems(HorizontalAlign.Start)
  }

  /** 2.2.0 项9：记录方式清单面板（参考橘子记账的多种记账入口，给出本应用可用的 8 种触发方式（已按用户要求移除摇一摇） */
  @Builder
  triggerSheet() {
    Column({ space: 12 }) {
      Row() {
        Text('记录方式')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(18)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
        Blank()
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([$r('app.color.color_text_tertiary')])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .onClick(() => {
          this.showTriggerSheet = false;
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 10 }) {
          ForEach(this.triggerMethods, (m: TriggerMethodInfo) => {
            Column({ space: 3 }) {
              Row({ space: 8 }) {
                Text(m.active ? '●' : '○')
                  .fontSize(11)
                  .fontColor(m.active ? this.tone.accent : $r('app.color.color_text_tertiary'))
                Text(m.name)
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(14)
                  .fontWeight(Weight.TITLE)
                  .fontColor($r('app.color.color_text_primary'))
                Blank()
                Text(m.active ? '已提供' : '未提供')
                  .fontFamily(Typography.SANS_FAMILY)
                  .fontSize(11)
                  .fontColor(m.active ? this.tone.accent : $r('app.color.color_text_tertiary'))
              }
              .width('100%')

              Text(m.desc)
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(12)
                .fontColor($r('app.color.color_text_secondary'))
                .width('100%')
              Text('怎么用：' + m.howTo)
                .fontFamily(Typography.SANS_FAMILY)
                .fontSize(11)
                .fontColor($r('app.color.color_text_tertiary'))
                .width('100%')
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.color_input_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }, (m: TriggerMethodInfo): string => m.id)
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: 420 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)

      Text('关闭')
        .fontFamily(Typography.SANS_FAMILY)
        .fontSize(14)
        .fontColor($r('app.color.color_text_secondary'))
        .textAlign(TextAlign.Center)
        .width('100%')
        .height(44)
        .backgroundColor($r('app.color.color_card_sand'))
        .borderRadius(Radius.BUTTON)
        .onClick(() => {
          this.showTriggerSheet = false;
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: 20 })
    .alignItems(HorizontalAlign.Start)
  }

  /** R28 紧凑概览：统计一行卡片 */
  @Builder
  compactOverview() {    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.todoCount.toString())
          .fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor(this.tone.accent)
        Text('待办').fontSize(11).fontColor($r('app.color.color_text_tertiary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Center)
      Column({ space: 2 }) {
        Text(this.completedCount.toString())
          .fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary'))
        Text('已完成').fontSize(11).fontColor($r('app.color.color_text_tertiary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Center)
      Column({ space: 2 }) {
        Text(this.todayItems.length.toString())
          .fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary'))
        Text('今日').fontSize(11).fontColor($r('app.color.color_text_tertiary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .padding({ top: 12, bottom: 12, left: 8, right: 8 })
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
  }

  /** 原单栏首页逻辑（窄屏路径，内容不变） */
  @Builder
  buildHomeSingleColumn() {
    Column({ space: 0 }) {
      Refresh({ refreshing: this.isLoading, offset: 40 }) {
        List({ space: 0 }) {
          // 顶部让位：标题栏高度。内容从这里起，向上滚动时穿过玻璃标题栏（R18 口径不变）
          ListItem() {
            // R38：标题栏已隐藏，只留状态栏下呼吸位
            Row().width('100%').height(Layout.CONTENT_TOP_GAP)
          }

          ListItem() {
            PosterHeader({
              greeting: this.greeting,
              dateLabel: this.dateLabel,
              aiText: this.aiText,
              aiSource: this.aiSource,
              todoCount: this.todoCount,
              completedCount: this.completedCount,
              weekActivity: this.weekActivity,
              mentionCount: this.mentionCount,
              importantCount: this.importantCount,
              todayCount: this.todayItems.length,
              dueHint: this.dueHint,
              accent: this.tone.accent,
              accentSoft: this.tone.accentSoft,
              isDark: this.isDark,
              onTodoTap: () => {
                // R37：清理重复赋值（原同一行写两次，无功能差异但误导阅读）
                this.currentTab = 1;
              }
            })
          }

          ListItem() {
            this.buildImportCard()
          }

          if (this.showMorningBrief) {
            ListItem() {
              this.buildBriefCard()
            }
          }

          // R37：洞察 + AI 问答合并为一行双格工具入口。
          // 旧版两张整宽入口卡各占 ~64vp，一屏内情报流被压到第四屏；
          // 合并后只占一格（~64vp），把首屏让位给导入与情报流本身。
          ListItem() {
            this.buildToolRow()
          }

          // R21-DEDUP：删除独立的「AI 建议」卡。
          // 顶部 PosterHeader 里已有「AI 简报」，两张卡都是 AI 文案、产品定位重复，
          // 一屏出现两段 AI 生成的话非常啰嗦。腾出的空间留给导入卡与待办列表。
          ListItem() {
            this.buildCategoryBar()
          }

          // ——— 情报流：加载骨架 / 错误态 / 空态 / 卡片 ———
          if (this.isLoading && this.filteredItems.length === 0) {
            ListItem() {
              this.buildFeedSkeleton()
            }
          } else if (this.loadError) {
            ListItem() {
              this.buildFeedError()
            }
          } else if (this.filteredItems.length === 0) {
            ListItem() {
              this.buildFeedEmpty()
            }
          } else {
            ForEach(this.filteredItems, (item: IntelligenceItem) => {
              ListItem() {
                IntelligenceCard({
                  item: item,
                  onComplete: (id: number) => {
                    this.markItemCompleted(id);
                  },
                  onShare: (item: IntelligenceItem) => {
                    this.shareItem(item);
                  },
                  onSelect: (it: IntelligenceItem) => {
                    this.openItemDetail(it);
                  }
                })
              }
              // R21-REV：卡片间距统一 16vp（任务书 Step 3 口径）
              .margin({ bottom: 16 })
            }, (item: IntelligenceItem): string =>
              item.id.toString() + '_' + item.isCompleted.toString() + '_' + item.summary)
          }
        }
        .width('100%')
        .height('100%')
        // 悬浮 Dock 真实占位：Dock 底距 + 胶囊高度 + 12vp 呼吸位。
        // 用 List 底部内边距收住视口，空态/短列表不会被 Dock 盖住（contentEndOffset 只加滚动余量，治不了短内容）。
        .padding({ left: 20, right: 20, bottom: this.dockBottom() + Layout.TAB_BAR_HEIGHT + 12 })
        .scrollBar(BarState.Off)
        // R21-BUGFIX：空态下关掉弹性回弹。内容不足一屏时 Spring 会让整页跟着
        // 拖拽/误触上下弹一下，与空状态的静态陈述冲突；有卡片时保留回弹手感。
        .edgeEffect(this.filteredItems.length === 0 ? EdgeEffect.None : EdgeEffect.Spring)
        .fadingEdge(false)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      }
      .width('100%')
      .layoutWeight(1)
      .onRefreshing(() => {
        this.refreshData();
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  @Builder
  buildImportCard() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column({ space: 10 }) {
        Row() {
          // V7：点标题打开完整手动导入面板（拆条预览 / 勾选 / 语音 / 更多方式）
          Row({ space: 2 }) {
            Text('导入一条群消息')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(FontSize.CARD_TITLE)
              .fontWeight(500)
              .fontColor($r('app.color.color_text_primary'))
              .letterSpacing(0)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(12)
              .fontColor([$r('app.color.color_text_tertiary')])
          }
          .layoutWeight(1)
          .onClick(() => {
            this.showImportSheet = true;
          })
          // 2.2.0：语音输入 + 「更多记录方式」入口（2.3.3 符号收口，无 Emoji）
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.mic'))
              .fontSize(14)
              .fontColor([this.voiceListening ? this.tone.accent : $r('app.color.color_text_tertiary')])
            Text(this.voiceListening ? '正在听…' : '语音')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(FontSize.CAPTION)
              .fontColor(this.voiceListening ? this.tone.accent : $r('app.color.color_text_tertiary'))
          }
          .padding({ left: 4, right: 4 })
          .onClick(() => {
            this.startVoiceInput();
          })
          Row({ space: 2 }) {
            Text('更多')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(FontSize.CAPTION)
              .fontColor(this.tone.accent)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(12)
              .fontColor([this.tone.accent])
          }
          .padding({ left: 4, right: 2 })
          .onClick(() => {
            this.showTriggerSheet = true;
          })
        }
        .width('100%')

        TextInput({ text: this.injectText, placeholder: '粘贴群消息，例如：@我 明天下午3点前请提交报名表' })
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(FontSize.BODY)
          .height(44)
          .backgroundColor($r('app.color.color_input_bg'))
          .borderRadius(Radius.BUTTON)
          .padding({ left: 12, right: 12 })
          // 默认光标为系统蓝，显式绑定主题色（系统蓝清洗）
          .caretColor(this.tone.accent)
          .placeholderColor($r('app.color.color_text_tertiary'))
          .onChange((value: string) => {
            this.injectText = value;
            // 接续源端：同步草稿到应用级状态桥（不改业务主链路）
            ContinuationStateService.getInstance().setDraftText(value);
          })

        Button('导入并提炼')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(FontSize.BODY)
          .fontWeight(Weight.TITLE)
          .fontColor(Color.White)
          .backgroundColor(this.tone.accent)
          .borderRadius(22)
          .height(44)
          .width('100%')
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: MotionToken.PRESS_SCALE })
          .animation({ curve: MotionToken.bouncy, duration: MotionToken.DURATION })
          .onClick(() => {
            this.injectTestMessage();
          })

        // R21-LIVEVIEW 降级态：实况窗不可用（模拟器/无 AGC 权益/服务未开启）时，
        // 进度回落为导入卡下方的细进度条；实况窗可用时由系统胶囊呈现，此处不画。
        if (this.lvActive && this.lvFallback) {
          Column({ space: 6 }) {
            Text('正在提炼… ' + this.lvProgress + '%')
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(12)
              .fontColor($r('app.color.color_text_secondary'))
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(4)
                .borderRadius(2)
                .backgroundColor(this.tone.accentSoft)
              Row()
                .width(this.lvProgress.toString() + '%')
                .height(4)
                .borderRadius(2)
                .backgroundColor(this.tone.accent)
                .animation({ duration: 160, curve: Curve.EaseOut })
            }
            .width('100%')
            .height(4)
          }
          .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(18)
      .backgroundColor($r('app.color.color_bg_card'))
      .border({ width: 1, color: $r('app.color.color_card_hairline') })
      .borderRadius(Radius.CARD)
      // V7 B3：手机端完整手动导入面板（拆条预览 / 勾选 / 语音 / 更多方式），点标题打开
      .bindSheet(this.showImportSheet, this.importSheet(), {
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: false,
        backgroundColor: $r('app.color.color_bg_card'),
        onDisappear: () => {
          this.showImportSheet = false;
        }
      })
    }
    .width('100%')
    .borderRadius(Radius.CARD)
    .backgroundColor(Color.Transparent)
    .margin({ top: 12, bottom: 16 })
    // 2.2.0 项9：记录方式清单半模态
    .bindSheet(this.showTriggerSheet, this.triggerSheet(), {
      height: SheetSize.FIT_CONTENT,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.color_bg_card'),
      onDisappear: () => {
        this.showTriggerSheet = false;
      }
    })
  }

  /** 累计统计提示卡（可关闭）。R19 保留原逻辑与文案口径，仅下移到信息流内。 */
  @Builder
  buildBriefCard() {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(36)
          .height(36)
          .fill(this.tone.accentSoft)
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize(18)
          .fontColor([this.tone.accent])
      }
      .width(36)
      .height(36)

      Column({ space: 2 }) {
        Text('累计统计')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
        Text(`全部未处理 · @我 ${this.mentionCount} · 待办 ${this.todoCount} · 重要 ${this.importantCount}`)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
        Text('下方列表仅展示今日情报，统计为全部历史累计')
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(14)
          .fontColor([$r('app.color.color_text_tertiary')])
      }
      .width(32)
      .height(32)
      .onClick(() => {
        this.closeMorningBrief();
      })
    }
    .width('100%')
    .padding(Spacing.MD)
    .backgroundColor($r('app.color.color_bg_card'))
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .borderRadius(Radius.CARD)
    .margin({ bottom: Spacing.MD })
  }

  /**
   * 分类标签行。R19 由 Tabs 改为标签行：Tabs 的 TabContent 会自带裁剪与嵌套滚动，
   * 与"整页单一滚动体"冲突；筛选逻辑仍走 filterByTab()，业务口径零改动。
   */
  // R22-FINAL 死代码清理：buildAgentTipCard（R19-3 主动 Agent 洞察卡）自
  // R21-DEDUP 起已无渲染树调用点，本体与配套状态/方法链整体删除。

  /** 数据洞察入口：放在信息流靠前位置，避免画报区被功能入口污染 */
  /**
   * R37：首页工具行——「数据洞察」与「AI 问答」各一格，替代旧版两张整宽入口卡。
   * 单格 = 符号图标 + 标题 + 微副标 + 主题色箭头；两格之间发丝线分隔。
   * 这两个入口是「次要路径」，视觉权重必须低于导入卡与情报卡（Hearthly 密度原则：
   * 首屏只保留一条主行动线 + 一条信息流，其余入口降为一行）。
   */
  @Builder
  buildToolCell(title: string, subtitle: string, icon: Resource, index: number) {
    Row({ space: 10 }) {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([this.tone.accent])
        .width(36)
        .height(36)
        .borderRadius(10)
        .backgroundColor(this.tone.accentSoft)

      Column({ space: 2 }) {
        Text(title)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
          .maxLines(1)
        Text(subtitle)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([this.tone.accent])
    }
    .layoutWeight(1)
    .padding({ left: 14, right: 12, top: 14, bottom: 14 })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: MotionToken.PRESS_SCALE })
    .onClick(() => {
      // R23-IA：洞察 / AI 问答都是主 Tab 直达，不再走路由
      this.currentTab = index;
    })
  }

  @Builder
  buildToolRow() {
    Row({ space: 0 }) {
      this.buildToolCell('数据洞察', '30 天节奏与画像', $r('sys.symbol.square_grid_2x2'), 2)
    }
    .width('100%')
    .backgroundColor($r('app.color.color_bg_card'))
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .borderRadius(Radius.CARD)
    .margin({ bottom: 16 })
  }

  /** @deprecated R37 起由 buildToolRow 取代，保留参考：旧版整宽洞察入口卡 */
  @Builder
  buildInsightsEntry() {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text('数据洞察')
          .fontFamily(Typography.FAMILY)
          .fontSize(14)
          .fontWeight(Weight.TITLE)
          .fontColor($r('app.color.color_text_primary'))
        Text('近 30 天节奏 · 时段分布 · 来源画像')
          .fontFamily(Typography.FAMILY)
          .fontSize(FontSize.MICRO)
          .fontWeight(Weight.LIGHT)
          .fontColor($r('app.color.color_text_tertiary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('›')
        .fontFamily(Typography.FAMILY)
        .fontSize(18)
        .fontColor(this.tone.accent)
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 16, bottom: 16 })
    // R21-STEP3（Hearthly）：入口卡改为白底 + 极浅阴影，强调色只留给箭头，
    // 避免整页出现第二块"有颜色的卡"（旧版是 accentSoft 蓝底，抢了大卡的视线）。
    .backgroundColor($r('app.color.color_bg_card'))
    .borderRadius(Radius.CARD)
    .shadow(ShadowToken.hearthCard)
    .margin({ bottom: 16 })
    .onClick(() => {
      // R21-STEP2：洞察已是独立 Tab，不再走路由（原路由会在 Tabs 之上再压一层页面）
      // R37：已废弃由 buildToolRow 取代，此处仅清理历史遗留的重复赋值
      this.currentTab = 2;
    })
  }

  @Builder
  buildCategoryBar() {
    Row({ space: 8 }) {
      ForEach(this.categoryLabels, (label: string, index: number) => {
        Text(label)
          .fontFamily(Typography.SANS_FAMILY)
          .fontSize(13)
          .fontWeight(this.categoryTabIndex === index ? Weight.TITLE : Weight.BODY)
          .fontColor(this.categoryTabIndex === index ? Color.White : $r('app.color.color_text_secondary'))
          // R36：未选中不再铺 accentSoft（五枚浅赤陶胶囊并排 = 一整条浅红色块），
          // 改为白底 + 发丝描边；选中才上主题色，视觉上"只有一个重点"。
          .backgroundColor(this.categoryTabIndex === index
            ? this.tone.accent
            : $r('app.color.color_bg_card'))
          .border({
            width: 1,
            color: this.categoryTabIndex === index
              ? this.tone.accent
              : $r('app.color.color_card_hairline')
          })
          .height(34)
          .textAlign(TextAlign.Center)
          .padding({ left: 15, right: 15 })
          .borderRadius(Radius.CAPSULE)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: MotionToken.PRESS_SCALE })
          // 切换时给选中标签一个弹入：缩放 + 动模糊，220ms 后模糊归零
          .scale({ x: this.categoryTabIndex === index ? 1.0 : 0.96, y: this.categoryTabIndex === index ? 1.0 : 0.96 })
          .motionBlur({ radius: this.chipBlur, anchor: { x: 0.5, y: 0.5 } })
          .animation({ curve: MotionToken.bouncy, duration: MotionToken.DURATION })
          .onClick(() => {
            this.getUIContext().animateTo({
              duration: 200,
              curve: MotionToken.bouncy,
              onFinish: () => {
                this.chipBlur = 0;
              }
            }, () => {
              this.categoryTabIndex = index;
              this.chipBlur = 6;
            });
            this.filterByTab();
          })
      }, (label: string): string => label)
    }
    .width('100%')
    .margin({ top: 4, bottom: 12 })
  }

  /**
   * R21-STEP1：情报流三态拆成独立的 ListItem 内容。
   * 旧实现把三态与卡片列表全塞在一个 Column 里，作为 List 的唯一子节点，
   * 既失去列表虚拟化，也让"每种状态都应是列表项"的结构不可见。
   */
  @Builder
  buildFeedSkeleton() {
    Column({ space: 10 }) {
      ForEach([0, 1, 2, 3], () => {
        Row({ space: 12 }) {
          Column()
            .width(36)
            .height(18)
            .borderRadius(6)
            .backgroundColor($r('app.color.color_skeleton'))

          Column({ space: 8 }) {
            Column()
              .width('80%')
              .height(16)
              .borderRadius(4)
              .backgroundColor($r('app.color.color_skeleton'))
            Column()
              .width('50%')
              .height(12)
              .borderRadius(4)
              .backgroundColor($r('app.color.color_skeleton_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(20)
        .backgroundColor($r('app.color.color_bg_card'))
        .borderRadius(Radius.CARD)
        .shadow(ShadowToken.flat.near)
      }, (index: number): string => index.toString())
    }
    .width('100%')
  }

  @Builder
  buildFeedError() {
    ErrorState({
      title: '数据加载失败',
      subtitle: '数据库读取异常，请重试或重启应用',
      actionLabel: '重新加载',
      onRetry: () => {
        this.refreshData();
      }
    })
  }

  @Builder
  buildFeedEmpty() {
    EmptyState({
      icon: $r('sys.symbol.doc_text'),
      title: '暂无情报',
      subtitle: '把群消息粘贴进来，或用系统分享发送到本应用，本地规则会提炼出待办与重要信息'
    })
      .margin({ top: 8 })
  }

}

@ComponentV2
struct IntelligenceCard {
  @Param item: IntelligenceItem = new IntelligenceItem();
  @Param onComplete: (id: number) => void = () => {};
  @Param onShare: (item: IntelligenceItem) => void = () => {};
  @Param onSelect: (item: IntelligenceItem) => void = () => {};
  @Local pressed: boolean = false;

  getCategoryColor(): ResourceColor {
    switch (this.item.category) {
      case IntelligenceCategory.MENTION_ME: return $r('app.color.color_tag_mention');
      case IntelligenceCategory.TODO: return $r('app.color.color_todo_accent');
      case IntelligenceCategory.IMPORTANT: return $r('app.color.color_tag_important');
      case IntelligenceCategory.OTHER: return $r('app.color.color_tag_other');
      default: return $r('app.color.color_disabled');
    }
  }

  getCategoryLabel(): string {
    switch (this.item.category) {
      case IntelligenceCategory.MENTION_ME: return '@我';
      case IntelligenceCategory.TODO: return '待办';
      case IntelligenceCategory.IMPORTANT: return '重要';
      // OTHER 里被判定为可执行任务的消息（如「明天下午3点前交实验报告」）按实际语义标为待办
      default: return this.item.hasAction ? '待办' : '其他';
    }
  }

  /**
   * TASK-03-R1：来源标签与置信度分档互相独立。
   * api 来源按置信度三档配色；rule / legacy 来源固定灰色。
   */
  isApiSource(): boolean {
    return this.item.processSource === 'api';
  }

  getConfidenceColor(): ResourceColor {
    if (this.isApiSource()) {
      if (this.item.confidence >= 0.8) {
        return $r('app.color.color_todo_accent');
      } else if (this.item.confidence >= 0.6) {
        return $r('app.color.color_tag_important');
      }
    }
    return $r('app.color.color_disabled');
  }

  getConfidenceLabel(): string {
    if (this.item.processSource === 'rule') {
      return '规则';
    }
    if (this.isApiSource()) {
      if (this.item.confidence >= 0.8) {
        return '高置信';
      } else if (this.item.confidence >= 0.6) {
        return '中置信';
      }
      return '低置信';
    }
    // legacy（v4 迁移前历史数据）及其他未知值
    return '历史';
  }

  isOverdue(): boolean {
    if (!this.item.hasAction || this.item.isCompleted) {
      return false;
    }
    if (!this.item.dueTime) {
      return false;
    }
    const dueTime = new Date(this.item.dueTime).getTime();
    return dueTime < Date.now();
  }

  getTitleColor(): ResourceColor {
    if (this.isOverdue()) {
      return $r('app.color.color_overdue');
    }
    return $r('app.color.color_text_primary');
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
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.getTitleColor())
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .decoration({ type: this.item.isCompleted ? TextDecorationType.LineThrough : TextDecorationType.None })

        Row({ space: 8 }) {
          Text(this.item.appName)
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
          if (this.item.sender) {
            Text(this.item.sender)
              .fontFamily(Typography.SANS_FAMILY)
              .fontSize(11)
              .fontColor($r('app.color.color_text_tertiary'))
          }
          Blank()
          // 来源/置信度标签（api 三档、rule 规则、legacy 历史）
          Text(this.getConfidenceLabel())
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor(this.getConfidenceColor())
          Text(DateUtils.formatTime(this.item.timestamp))
            .fontFamily(Typography.SANS_FAMILY)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // R21-STEP3：完成按钮统一为 44×44 圆形热区（与待办页口径一致）
      Stack({ alignContent: Alignment.Center }) {
        if (this.item.isCompleted) {
          Circle().width(26).height(26).fill($r('app.color.color_todo_accent'))
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(15)
            .fontColor([Color.White])
        } else {
          Circle()
            .width(26)
            .height(26)
            .fill(Color.Transparent)
            .stroke($r('app.color.color_stroke'))
            .strokeWidth(1.5)
        }
      }
      .width(44)
      .height(44)
      .borderRadius(22)
      .onClick(() => {
        this.onComplete(this.item.id);
      })

      // 分享按钮（2.3.4：符号收口）
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.arrowshape_turn_up_right_fill'))
          .fontSize(15)
          .fontColor([$r('app.color.color_text_tertiary')])
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .onClick(() => {
        this.onShare(this.item);
      })
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.color_bg_card'))
    .border({ width: 1, color: $r('app.color.color_card_hairline') })
    .borderRadius(Radius.CARD)
    .scale({ x: this.pressed ? 0.96 : 1.0, y: this.pressed ? 0.96 : 1.0 })
    .animation({ duration: 150, curve: Curve.EaseOut })
    .gesture(
      TapGesture()
        .onAction(() => {})
    )
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.pressed = true;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      this.onSelect(this.item);
    })
  }
}
