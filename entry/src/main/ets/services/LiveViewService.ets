import { liveViewManager } from '@kit.LiveViewKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { wantAgent, Want, WantAgent } from '@kit.AbilityKit';

const DOMAIN = 0x0006;
const TAG = 'LiveViewService';

/**
 * LiveViewService —— 华为实况窗（Live View Kit）适配层
 *
 * 设计目标（与业务解耦）：
 *   1. 页面只调语义化方法（startAiExtract / updateAiExtract / stopAiExtract /
 *      startFocus / stopFocus），不 import 任何 Live View 类型；
 *   2. 能力检测走 `canIUse('SystemCapability.LiveView.LiveViewService')`，
 *      模拟器 / 未开通 AGC 权益 / 服务未开启时**一律静默降级**为 `mode: 'fallback'`，
 *      绝不抛错中断业务；
 *   3. 降级时把「进度/倒计时」以状态交还页面，页面用自己的 UI 呈现。
 *
 * ————————————————————————————————————————————————————————————————
 * 【SDK 事实清单】（来源：hms/ets/api/@hms.core.liveview.liveViewManager.d.ts
 *  与 device.harmonyos.com《Live View Kit 简介》，实测核对，非任务书转述）
 *
 *  1. syscap 是 `SystemCapability.LiveView.LiveViewService`；
 *     **不是** `SystemCapability.Applications.LiveView`（SDK 中不存在，canIUse 恒 false）。
 *  2. API 面：isLiveViewEnabled() / startLiveView() / updateLiveView() /
 *     stopLiveView() / getActiveLiveView()，返回 LiveViewResult { resultCode, message }。
 *  3. 数据主体是 `LiveView { id, event, sequence?, isMute?, timer?, liveViewData }`；
 *     `LiveViewData { primary, capsule?, external? }`。卡片内容由 primary.layoutData
 *     选一种布局（ProgressLayout / PickupLayout / FlightLayout / ScoreLayout /
 *     NavigationLayout）；**不存在**名为 LiveViewData 的"模板 DSL"。
 *  4. `event` 必须落在官方场景 EVENT 白名单（TAXI/DELIVERY/FLIGHT/TRAIN/QUEUE/
 *     PICK_UP/SCORE/RENT/TIMER/SUBSCRIBE_TIMER/WORKOUT/NAVIGATION/…）。
 *     官方《准入原则》明文不适用「事项待办」「AI 对话时长」；
 *     「专注时刻 / 番茄时钟」对应 `TIMER`（仅限工具类应用申请，仅端侧创建与更新）。
 *  5. 流控（官方 FAQ）：应用级 创建≤10 次/秒、更新≤20 次/秒；系统级 15/30。
 *     超限直接丢弃不下发（错误码 1003500008 "Over max number liveViews per second"）。
 *     官方建议：秒级倒计时交给计时器占位符/胶囊自走字，**不要**用更新接口刷秒数。
 *  6. 倒计时两件套（官方机制）：
 *     - 胶囊态：TimerCapsule（CAPSULE_TYPE_TIMER=2），`time` 为**毫秒时长初值**
 *       （系统每秒自动走字），isCountdown=true 表示倒计时；
 *     - 卡片态：LiveView.timer { time, isCountdown, isPaused } + 文本占位符
 *       `${placeholder.timer}`，系统自动刷新占位符文本。
 *  7. 卡片快捷按钮是 `LayoutData.serviceButtons: ServiceButton[]`
 *     （{ name, clickAction: WantAgent }，5.1.1(19) 起）；
 *     **不是** postCardAction（那是桌面卡片 Form 机制）。点击回调经 WantAgent
 *     拉起应用并携带 parameters，由 EntryAbility.onNewWant 消费。
 *  8. RichText = { text, textColor? }，**无字体/字号控制**——胶囊数字由系统
 *     按系统字体渲染（任务书"衬线体大数字"只能在应用内降级 UI / Mock 预览实现）。
 *  9. 胶囊退场动效由系统控制，App 只能调 stopLiveView（"呼吸后消失"同理）。
 * 10. 模拟器：官方称本 Kit 支持模拟器但有差异（不支持地理围栏提醒、雨雪动效背景、
 *     连续服务按钮）；另需 AGC 实况窗权益（未开通报 1003500005）与系统开关
 *     （未开启报 1003500004）。以上任一门槛失败都走降级。
 * ————————————————————————————————————————————————————————————————
 */

/** 实况窗当前运行模式 */
export type LiveViewMode = 'live' | 'fallback';

/** 一次实况窗会话的状态快照，页面据此决定是否画降级 UI */
export interface LiveViewState {
  mode: LiveViewMode;
  /** canIUse 是否通过 */
  supported: boolean;
  /** isLiveViewEnabled 的探测结果（未探测时为 false） */
  enabled: boolean;
  /** 是否已成功 start */
  active: boolean;
  /** 降级原因（用于日志与页面提示，不面向最终用户展示技术细节） */
  reason: string;
}

/** 场景二「标记完成」快捷按钮回调的 Want 参数键（EntryAbility 消费） */
export const LV_ACTION_KEY: string = 'liveViewAction';
export const LV_ACTION_COMPLETE_TASK: string = 'completeTask';
export const LV_TASK_ID_KEY: string = 'taskId';

// ————————————————————————————————————————————————————————————————
// 【Mock UI 模板 · 色值与排版标注】（与 Hearthly 设计令牌同源；
//  真机上胶囊/卡片由系统渲染，以下为数据模板 + 应用内 Mock 预览共用的品牌色）
// ————————————————————————————————————————————————————————————————
/** 品牌紫（主操作/进度填充/胶囊底）＝ color_primary #6D28A6 */
export const LV_COLOR_BRAND: string = '#6D28A6';
/** 卡片进度条轨道（极浅紫）＝ 品牌紫 10% 叠白 */
export const LV_COLOR_TRACK: string = '#EAE0F4';
/** 卡片正文强调字色（近黑，浅底可读） */
export const LV_COLOR_TEXT: string = '#111827';
/** 标记完成按钮文字（白） */
export const LV_COLOR_ON_BRAND: string = '#FFFFFF';

/** 限流：应用级更新 ≤20 次/秒（官方）。本服务节流到 ~6.7 次/秒留足余量。 */
const MIN_UPDATE_INTERVAL_MS: number = 150;
/**
 * keepTime（primary.keepTime）：实况窗结束后仍保留展示的时长。
 * SDK 未标注单位，官方样例传 15；按"秒"理解传 30（待真机标定，见报告）。
 */
const KEEP_TIME_AFTER_END: number = 30;

/** 内部启动参数 */
interface StartParams {
  event: string;
  title: string;
  contentText: string;
  /** 卡片内容是否使用 ${placeholder.timer} 倒计时占位符（配合 liveView.timer） */
  useTimerPlaceholder: boolean;
  /** 计时初值（毫秒）：TimerCapsule.time 与 LiveView.timer.time 共用 */
  timerMs?: number;
  /** 0~100，仅进度场景使用（ProgressCapsule + ProgressLayout） */
  percent?: number;
  /** 专注任务 id：非空时卡片挂「标记完成」ServiceButton（WantAgent 回调） */
  completeTaskId?: number;
}

export class LiveViewService {
  private static instance: LiveViewService | null = null;

  /**
   * 场景一 event。
   * ⚠️ 合规提示：官方 EVENT 白名单中**没有**「AI 提炼/解析进度」场景
   *    （且明文不适用「AI 对话时长」类）。此处保留自定义 event 以完成技术封装，
   *    AGC 权益申请阶段大概率被拒或需官方特批——见任务报告。
   */
  static readonly EVENT_AI_EXTRACT: string = 'AI_EXTRACT';
  /** 场景二 event：官方 TIMER（专注时刻/番茄时钟，工具类应用限定） */
  static readonly EVENT_FOCUS: string = 'TIMER';

  /** 当前会话 id；0 表示没有活动会话 */
  private liveViewId: number = 0;
  /** 序号：update 时递增，服务端按序号校验顺序，乱序会报 1003500011 */
  private sequence: number = 0;
  /** 最近一次进度更新的时间戳，用于节流 */
  private lastPushAt: number = 0;
  /** 当前会话参数（update 时复用 title 等字段，避免被空串覆盖） */
  private session: StartParams | null = null;
  /** 场景二「标记完成」按钮的 WantAgent（startFocus 时预构建） */
  private completeAction: WantAgent | null = null;

  static getInstance(): LiveViewService {
    if (!LiveViewService.instance) {
      LiveViewService.instance = new LiveViewService();
    }
    return LiveViewService.instance;
  }

  /** 纯能力探测，不发请求、不抛错 */
  isSupported(): boolean {
    try {
      return canIUse('SystemCapability.LiveView.LiveViewService');
    } catch (error) {
      return false;
    }
  }

  /**
   * 探测实况窗是否真的可用。
   * 三层门槛都过一遍：syscap → 服务开启（1003500004）→ AGC 权益（1003500005，
   * 后者由 startLiveView 的 resultCode 体现）。
   */
  async probe(): Promise<LiveViewState> {
    const supported: boolean = this.isSupported();
    if (!supported) {
      return {
        mode: 'fallback', supported: false, enabled: false, active: false,
        reason: 'syscap 不支持（模拟器或无实况窗能力的设备）'
      };
    }
    try {
      const enabled: boolean = await liveViewManager.isLiveViewEnabled();
      return {
        mode: enabled ? 'live' : 'fallback', supported: true, enabled, active: false,
        reason: enabled ? '' : '实况窗服务未开启'
      };
    } catch (error) {
      const e = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'isLiveViewEnabled failed: %{public}s', JSON.stringify(e));
      return {
        mode: 'fallback', supported: true, enabled: false, active: false,
        reason: `探测失败 code=${e.code}`
      };
    }
  }

  // ————————————————————————————————————————————————
  // 场景一：AI 提炼进度（进度胶囊 + 进度可视化卡片）
  // ————————————————————————————————————————————————

  /**
   * 开始「AI 提炼」实况。
   * 胶囊态：进度胶囊（CAPSULE_TYPE_PROGRESS），文案"正在提炼…"；
   * 卡片态：ProgressLayout（LAYOUT_TYPE_PROGRESS）进度线，Hearthly 品牌绿。
   * @returns 状态快照；mode === 'fallback' 时调用方应改画页面内进度
   */
  async startAiExtract(): Promise<LiveViewState> {
    return this.start({
      event: LiveViewService.EVENT_AI_EXTRACT,
      title: '正在解析群消息',
      contentText: '正在提炼…',
      useTimerPlaceholder: false,
      percent: 0
    });
  }

  /** 推送提炼进度（0~100）。内部按 ~6.7 次/秒节流（官方应用级上限 20 次/秒） */
  async updateAiExtract(percent: number): Promise<LiveViewState> {
    const clamped: number = percent < 0 ? 0 : (percent > 100 ? 100 : Math.round(percent));
    return this.update(`正在提炼… ${clamped}%`, clamped);
  }

  async stopAiExtract(): Promise<LiveViewState> {
    return this.stop('已完成');
  }

  // ————————————————————————————————————————————————
  // 场景二：专注倒计时（官方 TIMER 场景：TimerCapsule + ${placeholder.timer}）
  // ————————————————————————————————————————————————

  /**
   * 开始专注计时。
   * 胶囊态：TimerCapsule，系统自走字（无需也不应逐秒 updateLiveView）；
   * 卡片态：任务名 + `${placeholder.timer}` 剩余时间（系统自动刷新）
   *         + 「标记完成」ServiceButton（WantAgent 回调 → EntryAbility 落库）。
   * 语义务必是"执行过程"（专注计时），不是"你有一条待办"——官方明文不适用「事项待办」。
   * @param taskTitle 任务名（卡片标题）
   * @param minutes 专注时长（分钟），默认 25（番茄钟）
   * @param taskId 任务 id；提供时卡片挂「标记完成」按钮
   */
  async startFocus(taskTitle: string, minutes: number, taskId?: number): Promise<LiveViewState> {
    const timerMs: number = Math.max(1, Math.round(minutes)) * 60 * 1000;
    // 「标记完成」WantAgent 预构建；失败不阻断（只是没有快捷按钮）
    this.completeAction = taskId !== undefined ? await this.buildCompleteAction(taskId) : null;
    return this.start({
      event: LiveViewService.EVENT_FOCUS,
      title: taskTitle,
      contentText: '专注中 · 剩余 ',
      useTimerPlaceholder: true,
      timerMs,
      completeTaskId: taskId
    });
  }

  async stopFocus(): Promise<LiveViewState> {
    return this.stop('专注已结束');
  }

  // ————————————————————————————————————————————————
  // 内部：统一的 start / update / stop
  // ————————————————————————————————————————————————

  private async start(p: StartParams): Promise<LiveViewState> {
    const state: LiveViewState = await this.probe();
    if (state.mode === 'fallback') {
      hilog.info(DOMAIN, TAG, 'start degraded: %{public}s', state.reason);
      return state;
    }
    try {
      this.sequence = 1;
      const liveView: liveViewManager.LiveView = await this.buildLiveView(p, this.sequence);
      const result: liveViewManager.LiveViewResult = await liveViewManager.startLiveView(liveView);
      if (result.resultCode === 0) {
        this.liveViewId = liveView.id;
        this.session = p;
        return { mode: 'live', supported: true, enabled: true, active: true, reason: '' };
      }
      // 1003500005 = 实况窗 AGC 权益未开通；1003500004 = 服务未开启。都按降级处理。
      hilog.warn(DOMAIN, TAG, 'startLiveView code=%{public}d msg=%{public}s',
        result.resultCode, result.message.toString());
      return {
        mode: 'fallback', supported: true, enabled: true, active: false,
        reason: `startLiveView 拒绝 code=${result.resultCode}`
      };
    } catch (error) {
      const e = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'startLiveView threw: %{public}s', JSON.stringify(e));
      return {
        mode: 'fallback', supported: true, enabled: true, active: false,
        reason: `startLiveView 异常 code=${e.code}`
      };
    }
  }

  private async update(contentText: string, percent?: number): Promise<LiveViewState> {
    if (this.liveViewId === 0 || this.session === null) {
      // 没有活动会话：处于降级态，静默返回，不制造错误日志
      return { mode: 'fallback', supported: this.isSupported(), enabled: false, active: false, reason: '无活动会话' };
    }
    // 节流：官方应用级 ≤20 次/秒，这里按 150ms 间隔（~6.7 次/秒）留余量
    const now: number = Date.now();
    if (now - this.lastPushAt < MIN_UPDATE_INTERVAL_MS) {
      return { mode: 'live', supported: true, enabled: true, active: true, reason: '' };
    }
    this.lastPushAt = now;
    this.sequence = this.sequence + 1;
    try {
      // 部分更新：只覆盖 primary，保留胶囊（TimerCapsule 自走字不受打扰）
      const p: StartParams = {
        event: this.session.event,
        title: this.session.title,
        contentText,
        useTimerPlaceholder: this.session.useTimerPlaceholder,
        timerMs: this.session.timerMs,
        percent,
        completeTaskId: this.session.completeTaskId
      };
      const liveView: liveViewManager.LiveView = await this.buildLiveView(p, this.sequence);
      await liveViewManager.updateLiveView(liveView);
      return { mode: 'live', supported: true, enabled: true, active: true, reason: '' };
    } catch (error) {
      const e = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'updateLiveView failed: %{public}s', JSON.stringify(e));
      return { mode: 'live', supported: true, enabled: true, active: true, reason: `更新失败 code=${e.code}` };
    }
  }

  private async stop(endText: string): Promise<LiveViewState> {
    if (this.liveViewId === 0) {
      this.session = null;
      this.completeAction = null;
      return { mode: 'fallback', supported: this.isSupported(), enabled: false, active: false, reason: '无活动会话' };
    }
    this.sequence = this.sequence + 1;
    try {
      const p: StartParams = this.session !== null ? this.session : {
        event: LiveViewService.EVENT_AI_EXTRACT,
        title: '',
        contentText: endText,
        useTimerPlaceholder: false
      };
      const liveView: liveViewManager.LiveView = await this.buildLiveView(p, this.sequence);
      await liveViewManager.stopLiveView(liveView);
      hilog.info(DOMAIN, TAG, 'stopLiveView ok id=%{public}d', this.liveViewId);
    } catch (error) {
      const e = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'stopLiveView failed: %{public}s', JSON.stringify(e));
    }
    this.liveViewId = 0;
    this.sequence = 0;
    this.session = null;
    this.completeAction = null;
    return { mode: 'live', supported: true, enabled: true, active: false, reason: '' };
  }

  /**
   * 构建「标记完成」快捷按钮的 WantAgent。
   * 点击后拉起 EntryAbility 并携带 liveViewAction=completeTask & taskId，
   * 由 onNewWant → handleLiveViewAction 落库（见 EntryAbility）。
   * 注意：这是 ServiceButton 的官方回调机制；postCardAction 仅适用于桌面卡片 Form。
   */
  private async buildCompleteAction(taskId: number): Promise<WantAgent | null> {
    try {
      const want: Want = {
        bundleName: 'com.notification.intelligence.pro',
        abilityName: 'EntryAbility',
        parameters: {
          'liveViewAction': LV_ACTION_COMPLETE_TASK,
          'taskId': String(taskId),
          'targetPage': 'pages/TodoPage'
        }
      };
      const info: wantAgent.WantAgentInfo = {
        wants: [want],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.CONSTANT_FLAG]
      };
      return await wantAgent.getWantAgent(info);
    } catch (error) {
      const e = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'buildCompleteAction failed: %{public}s', JSON.stringify(e));
      return null;
    }
  }

  /**
   * 构建 LiveViewData（Mock UI 模板的数据侧实现）。
   *
   * —— 胶囊态模板 ——
   *   场景一（进度）：ProgressCapsule（CAPSULE_TYPE_PROGRESS=3）
   *     backgroundColor = LV_COLOR_BRAND #6D28A6（品牌紫）
   *     content = "正在提炼… NN%"（12sp 系统字体，白字）
   *     progress = 0~100，indeterminate = false（明确进度，平滑推进由限频保证）
   *   场景二（倒计时）：TimerCapsule（CAPSULE_TYPE_TIMER=2）
   *     backgroundColor = LV_COLOR_BRAND #6D28A6
   *     content = "专注中"；time = 专注时长毫秒初值（系统每秒自走字）
   *     isCountdown = true（倒计时；"⏳ 25:00" 数字由系统渲染，字体不可控）
   *
   * —— 卡片态模板 ——
   *   primary.title    = 任务/场景名（加粗，16sp 系统字体）
   *   primary.content  = RichText[]（text + textColor #111827）；
   *                      场景二嵌 ${placeholder.timer} 占位符，系统自动刷新
   *   primary.layoutData = ProgressLayout（LAYOUT_TYPE_PROGRESS）
   *     progress        = 0~100（场景一：提炼进度；场景二：专注已过时长占比）
   *     color           = #6D28A6（进度填充）
   *     backgroundColor = #EAE0F4（轨道，品牌紫 10%）
   *     indicatorType   = INDICATOR_TYPE_OVERLAY（指示小图标压在进度线上）
   *     lineType        = LINE_TYPE_THICK_SOLID_LINE（粗实线，远距离可辨）
   *   layoutData.serviceButtons = [{ name: '标记完成', clickAction: WantAgent }]
   *     （isServiceButtonsDisplayed = true；仅场景二挂载）
   */
  private async buildLiveView(p: StartParams, seq: number): Promise<liveViewManager.LiveView> {
    if (this.liveViewId === 0) {
      // 新会话：分配一个本地 id（同一 App 内自增，保证唯一即可）
      this.liveViewId = Math.floor(Date.now() % 100000) + 1;
    }

    // —— 胶囊 ——
    const capsule: liveViewManager.CapsuleData = p.timerMs !== undefined
      ? {
          type: liveViewManager.CapsuleType.CAPSULE_TYPE_TIMER,
          status: 1,
          backgroundColor: LV_COLOR_BRAND,
          isContentDisplayed: true,
          content: '专注中',
          // SDK 事实：time 为毫秒时长初值（系统每秒自动走字），不是结束时间戳
          time: p.timerMs,
          isCountdown: true,
          isPaused: false
        } as liveViewManager.TimerCapsule
      : {
          type: liveViewManager.CapsuleType.CAPSULE_TYPE_PROGRESS,
          status: 1,
          backgroundColor: LV_COLOR_BRAND,
          isContentDisplayed: true,
          content: p.contentText,
          max: 100,
          progress: p.percent !== undefined ? p.percent : 0,
          indeterminate: false
        } as liveViewManager.ProgressCapsule;

    // —— 卡片布局（进度可视化模板）——
    const layout: liveViewManager.ProgressLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress: p.percent !== undefined
        ? p.percent
        : 0,
      color: LV_COLOR_BRAND,
      backgroundColor: LV_COLOR_TRACK,
      indicatorType: liveViewManager.IndicatorType.INDICATOR_TYPE_OVERLAY,
      lineType: liveViewManager.LineType.LINE_TYPE_THICK_SOLID_LINE
    };
    // 场景二挂「标记完成」快捷按钮（ServiceButton + WantAgent，5.1.1(19)+）
    if (p.completeTaskId !== undefined && this.completeAction !== null) {
      layout.serviceButtons = [{
        name: '标记完成',
        clickAction: this.completeAction
      } as liveViewManager.ServiceButton];
      layout.isServiceButtonsDisplayed = true;
    }

    // —— 卡片正文 ——
    const content: liveViewManager.RichText[] = p.useTimerPlaceholder
      ? [
          { text: p.contentText, textColor: LV_COLOR_TEXT },
          // 官方计时器占位符：系统每秒自动替换为剩余/已过时间，无需逐秒 update
          { text: '${placeholder.timer}', textColor: LV_COLOR_BRAND }
        ]
      : [{ text: p.contentText, textColor: LV_COLOR_TEXT }];

    const primary: liveViewManager.PrimaryData = {
      title: p.title,
      content,
      keepTime: KEEP_TIME_AFTER_END,
      layoutData: layout
    };

    const liveView: liveViewManager.LiveView = {
      id: this.liveViewId,
      event: p.event,
      sequence: seq,
      isMute: false,
      liveViewData: {
        primary,
        capsule
      }
    };
    // 场景二：LiveView 级计时器（驱动 ${placeholder.timer}；与胶囊自走字互不干扰）
    if (p.timerMs !== undefined) {
      liveView.timer = {
        time: p.timerMs,
        isCountdown: true,
        isPaused: false
      } as liveViewManager.LiveViewTimer;
    }
    return liveView;
  }
}
