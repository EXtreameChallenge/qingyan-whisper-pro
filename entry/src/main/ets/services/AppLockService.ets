import { userAuth } from '@kit.UserAuthenticationKit';
import { common } from '@kit.AbilityKit';
import { emitter } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentPreferenceService } from './AgentPreferenceService';

const DOMAIN = 0x0000;
const TAG = 'AppLockService';

/** 应用锁事件：Ability 前台化后通知 UI 层弹出验证遮罩 */
export const APP_LOCK_EVENT_ID: number = 4201;

/** 验证方式：system=系统生物识别；simulated=无生物识别硬件时的模拟遮罩（模拟器专用桩） */
export const LOCK_MODE_SYSTEM: string = 'system';
export const LOCK_MODE_SIMULATED: string = 'simulated';
/** R24：设备无生物识别但已设置应用密码时的解锁模式 */
export const LOCK_MODE_PASSWORD: string = 'password';
export const LOCK_MODE_OFF: string = 'off';

/** 本次前台是否需要上锁的裁决结果 */
export interface AppLockDecision {
  required: boolean;
  mode: string;
  reason: string;
}

/** 单次验证结果 */
export interface AuthOutcome {
  ok: boolean;
  message: string;
}

/**
 * R20 缺口二：真实应用锁拦截（UserAuthenticationKit）。
 *
 * 设计要点：
 * 1. 判定源唯一：`AgentPreferenceService` 中持久化的「应用锁」开关（ProfilePage 的 Toggle 写入）；
 * 2. 触发点：`EntryAbility.onForeground`（每次切回前台）——冷启动首帧由页面 onPageShow/aboutToAppear 消费同一 pending 标记；
 * 3. 双通道通知：先置 pending 标记（页面任意时刻可消费），再发 emitter 事件（已挂载页面即时响应），避免时序丢失；
 * 4. 真实验证：`userAuth.getUserAuthInstance` + 系统级人脸/指纹/PIN 弹窗，成功才解锁；
 * 5. 硬件缺失（本机模拟器无生物识别）时降级为**显式标注的模拟验证遮罩**，仅证明拦截时序生效，不冒充真实生物识别。
 */
export class AppLockService {
  private static instance: AppLockService | null = null;
  private agentPref: AgentPreferenceService = AgentPreferenceService.getInstance();
  private pending: boolean = false;
  private authInProgress: boolean = false;
  private unlockedAt: number = 0;
  private currentInstance: userAuth.UserAuthInstance | null = null;

  private constructor() {}

  static getInstance(): AppLockService {
    if (!AppLockService.instance) {
      AppLockService.instance = new AppLockService();
    }
    return AppLockService.instance;
  }

  async init(context: common.Context): Promise<void> {
    try {
      await this.agentPref.init(context);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'init failed: %{public}s', String(error));
    }
  }

  /** 开关状态（同步缓存，来自 Preferences） */
  isEnabled(): boolean {
    return this.agentPref.isAppLockSync();
  }

  /**
   * 生物识别可用性：逐个尝试指纹/人脸在 ATL3 下的可用状态。
   * `getAvailableStatus` 在不可用时抛错（错误码即原因），故用 try/catch 判定。
   */
  isBiometricAvailable(): boolean {
    let fingerprintOk: boolean = false;
    let faceOk: boolean = false;
    try {
      userAuth.getAvailableStatus(userAuth.UserAuthType.FINGERPRINT, userAuth.AuthTrustLevel.ATL3);
      fingerprintOk = true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'Fingerprint unavailable: code=%{public}d', err.code);
    }
    try {
      userAuth.getAvailableStatus(userAuth.UserAuthType.FACE, userAuth.AuthTrustLevel.ATL3);
      faceOk = true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'Face unavailable: code=%{public}d', err.code);
    }
    return fingerprintOk || faceOk;
  }

  /**
   * 前台化时调用：开关关闭则直接放行；开启则在抑制窗口外要求验证。
   * 抑制窗口（3s）用于避免系统验证弹窗自身引起的二次前台化造成连环上锁。
   */
  requestLockOnForeground(): AppLockDecision {
    if (!this.isEnabled()) {
      const off: AppLockDecision = { required: false, mode: LOCK_MODE_OFF, reason: '应用锁未开启' };
      return off;
    }
    if (Date.now() - this.unlockedAt < 3000) {
      const suppressed: AppLockDecision =
        { required: false, mode: LOCK_MODE_OFF, reason: '刚完成验证，抑制窗口内不重复上锁' };
      return suppressed;
    }
    this.pending = true;
    const mode: string = this.isBiometricAvailable() ? LOCK_MODE_SYSTEM : LOCK_MODE_SIMULATED;
    try {
      emitter.emit({ eventId: APP_LOCK_EVENT_ID });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'emit lock event failed: %{public}s', String(error));
    }
    const decision: AppLockDecision =
      { required: true, mode: mode, reason: this.isEnabled() ? '应用锁已开启' : '' };
    return decision;
  }

  /** 消费 pending 标记（同一前台周期只消费一次） */
  consumePending(): boolean {
    if (this.pending) {
      this.pending = false;
      return true;
    }
    return false;
  }

  markUnlocked(): void {
    this.pending = false;
    this.unlockedAt = Date.now();
  }

  isAuthInProgress(): boolean {
    return this.authInProgress;
  }

  /**
   * 发起系统级生物识别验证。回调只在前台线程触发一次：
   * - SUCCESS → 解锁；其它错误码（取消/失败/超时）→ 保持遮罩。
   */
  authenticate(callback: (outcome: AuthOutcome) => void): void {
    if (this.authInProgress) {
      return;
    }
    this.authInProgress = true;
    try {
      const authParam: userAuth.AuthParam = {
        challenge: new Uint8Array([21, 82, 0, 13, 7, 42, 99, 1]),
        authType: [userAuth.UserAuthType.FACE, userAuth.UserAuthType.FINGERPRINT, userAuth.UserAuthType.PIN],
        authTrustLevel: userAuth.AuthTrustLevel.ATL3
      };
      const widgetParam: userAuth.WidgetParam = {
        title: '验证身份以解锁 Whisper Pro',
        navigationButtonText: '取消'
      };
      const instance: userAuth.UserAuthInstance = userAuth.getUserAuthInstance(authParam, widgetParam);
      this.currentInstance = instance;
      const authCallback: userAuth.IAuthCallback = {
        onResult: (result: userAuth.UserAuthResult): void => {
          this.authInProgress = false;
          this.currentInstance = null;
          if (result.result === userAuth.UserAuthResultCode.SUCCESS) {
            this.markUnlocked();
            hilog.info(DOMAIN, TAG, 'User auth success');
            callback({ ok: true, message: '验证通过' });
          } else {
            hilog.warn(DOMAIN, TAG, 'User auth not passed: %{public}d', result.result);
            callback({ ok: false, message: '验证未通过（错误码 ' + result.result + '）' });
          }
        }
      };
      // R24：订阅认证过程提示。真机「一直验证不过」时，这里能直接看到失败原因
      // （如指纹比对失败/超时），比只拿最终 result 码更容易定位。
      const tipCallback: userAuth.AuthTipCallback = (tipInfo: userAuth.AuthTipInfo): void => {
        // 不把 enum 强转 number（ArkTS 会报 conversion 警告），直接按字符串输出
        hilog.info(DOMAIN, TAG, 'authTip type=%{public}s code=%{public}s',
          String(tipInfo.tipType), String(tipInfo.tipCode));
      };
      try {
        instance.on('authTip', tipCallback);
      } catch (tipError) {
        // 低版本不支持 authTip 时不影响主流程
        hilog.debug(DOMAIN, TAG, 'authTip not supported');
      }
      instance.on('result', authCallback);
      instance.start();
    } catch (error) {
      this.authInProgress = false;
      this.currentInstance = null;
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'User auth start failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      callback({ ok: false, message: '无法发起系统验证（错误码 ' + err.code + '）' });
    }
  }

  /** 取消进行中的系统验证（遮罩关闭时调用，防止悬挂会话） */
  cancelAuth(): void {
    try {
      if (this.currentInstance) {
        this.currentInstance.cancel();
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'cancel auth failed: %{public}s', String(error));
    }
    this.currentInstance = null;
    this.authInProgress = false;
  }
}
