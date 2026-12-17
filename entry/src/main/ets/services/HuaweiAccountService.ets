import { authentication } from '@kit.AccountKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';

const DOMAIN = 0x0009;
const TAG = 'HuaweiAccountService';

/**
 * 华为账号登录结果（Account Kit / LoginType.ID 个人开发者可用路径）。
 * 只携带 UnionID / OpenID，不涉及手机号（个人主体不可用一键登录）。
 */
export interface HuaweiLoginResult {
  ok: boolean;
  unionID: string;
  openID: string;
  nickName: string;
  avatarUri: string;
  message: string;
}

/** profile scope（昵称/头像）授权结果，失败时为空串，不阻断登录 */
export interface HuaweiProfileResult {
  ok: boolean;
  nickName: string;
  avatarUri: string;
  message: string;
}

/** 撤销授权 / 静默登录查询等布尔操作结果 */
export interface HuaweiOpResult {
  ok: boolean;
  message: string;
}

/**
 * 华为账号错误码 → 可执行中文说明。
 * 仅对已核实的官方错误码做具名解释，其余走通用兜底，不编造含义。
 * 来源：https://developer.huawei.com/consumer/cn/doc/harmonyos-references/errorcode-account-kit
 */
export function describeHuaweiAuthError(code: number): string {
  if (code === 1001500001) {
    return '应用指纹校验失败（1001500001）：请核对 AGC 登记的 SHA256 证书指纹与工程签名，并确认 module.json5 的 client_id 为真实值';
  }
  if (code === 1001500002) {
    return '重复请求（1001500002），请稍后重试';
  }
  if (code === 1001502001) {
    return '本机未登录华为账号（1001502001），请先到系统设置登录华为账号，或改用本地账号';
  }
  if (code === 1001502005) {
    return '网络异常（1001502005），请检查网络后重试，或改用本地账号';
  }
  if (code === 1001502009) {
    return '华为账号服务内部错误（1001502009），请稍后重试或改用本地账号';
  }
  if (code === 1001502012) {
    return '已取消华为账号授权（1001502012）';
  }
  if (code === 12300001) {
    return '系统服务异常（12300001），请稍后重试或改用本地账号';
  }
  if (code === 1005300001) {
    return '未同意用户协议，无法使用华为账号登录（1005300001）';
  }
  if (code > 0) {
    return `华为账号登录失败（错误码 ${code}），可改用本地账号`;
  }
  return '华为账号登录失败，请稍后重试或改用本地账号';
}

/**
 * 华为账号认证服务（Account Kit，仅个人开发者可用的「华为账号登录 LoginType.ID + 静默登录」）。
 *
 * 纯本地应用：客户端只读取 Account Kit 返回的 UnionID/OpenID（可选 profile 头像昵称），
 * 不建云侧账号体系、不向自建服务器传凭据。
 * 诚实边界：纯客户端读取响应/解析 ID Token 安全强度弱于官方推荐的「客户端取 Authorization Code → 服务端换 Token」链路；
 * 真实登录成功还依赖 AGC 真实 client_id 与签名 SHA256 指纹登记，未在真机实测前一律 NOT VERIFIED。
 */
export class HuaweiAccountService {
  private static instance: HuaweiAccountService | null = null;

  private constructor() {
  }

  static getInstance(): HuaweiAccountService {
    if (!HuaweiAccountService.instance) {
      HuaweiAccountService.instance = new HuaweiAccountService();
    }
    return HuaweiAccountService.instance;
  }

  /** 华为账号登录按钮（LoginType.ID）点击成功后，凭授权码换取/校验并读取 UnionID */
  async authorizeWithHuaweiID(context: common.UIAbilityContext): Promise<HuaweiLoginResult> {
    return this.runLogin(context, true);
  }

  /**
   * 静默登录（forceLogin=false）：本机已登录华为账号且此前授权过时，不弹登录页直接返回凭据；
   * 未登录 / 未授权时返回失败，由调用方降级为未登录或引导使用本地账号。
   */
  async silentLogin(context: common.UIAbilityContext): Promise<HuaweiLoginResult> {
    return this.runLogin(context, false);
  }

  private async runLogin(context: common.UIAbilityContext, forceLogin: boolean): Promise<HuaweiLoginResult> {
    try {
      const provider: authentication.HuaweiIDProvider = new authentication.HuaweiIDProvider();
      const request: authentication.LoginWithHuaweiIDRequest = provider.createLoginWithHuaweiIDRequest();
      request.forceLogin = forceLogin;
      request.state = util.generateRandomUUID(false);
      const controller: authentication.AuthenticationController =
        new authentication.AuthenticationController(context);
      const response: authentication.AuthenticationResponse = await controller.executeRequest(request);
      const loginResponse: authentication.LoginWithHuaweiIDResponse =
        response as authentication.LoginWithHuaweiIDResponse;
      const credential: authentication.LoginWithHuaweiIDCredential | undefined = loginResponse.data;
      if (!credential || credential.unionID.length === 0) {
        hilog.warn(DOMAIN, TAG, 'Huawei account login returned empty credential');
        return this.loginFail('未获取到华为账号标识');
      }
      const unionId: string = credential.unionID;
      const openId: string = credential.openID;
      // 可选：profile scope 获取昵称/头像，失败不阻断登录
      let nickName: string = '';
      let avatarUri: string = '';
      const profile: HuaweiProfileResult = await this.fetchProfile(context);
      if (profile.ok) {
        nickName = profile.nickName;
        avatarUri = profile.avatarUri;
      }
      hilog.info(DOMAIN, TAG, 'Huawei account login ok, forceLogin=%{public}d, unionID=%{public}s',
        forceLogin ? 1 : 0, this.maskId(unionId));
      return {
        ok: true,
        unionID: unionId,
        openID: openId,
        nickName: nickName,
        avatarUri: avatarUri,
        message: '华为账号登录成功'
      };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const code: number = err && err.code !== undefined ? err.code : 0;
      if (code === 1001500001) {
        hilog.error(DOMAIN, TAG, 'Huawei account login fingerprint FAILED: %{public}s',
          describeHuaweiAuthError(code));
      } else {
        hilog.warn(DOMAIN, TAG, 'Huawei account login unavailable: code=%{public}d msg=%{public}s',
          code, String(err && err.message !== undefined ? err.message : error));
      }
      return this.loginFail(describeHuaweiAuthError(code));
    }
  }

  /**
   * 拉取昵称/头像（profile scope，forceAuthorization=false 不重复弹授权窗）。
   * 失败仅记录日志并返回空资料，不阻塞登录主流程。
   */
  async fetchProfile(context: common.UIAbilityContext): Promise<HuaweiProfileResult> {
    try {
      const provider: authentication.HuaweiIDProvider = new authentication.HuaweiIDProvider();
      const request: authentication.AuthorizationWithHuaweiIDRequest =
        provider.createAuthorizationWithHuaweiIDRequest();
      request.scopes = ['openid', 'profile'];
      request.forceAuthorization = false;
      request.state = util.generateRandomUUID(false);
      const controller: authentication.AuthenticationController =
        new authentication.AuthenticationController(context);
      const response: authentication.AuthenticationResponse = await controller.executeRequest(request);
      const authResponse: authentication.AuthorizationWithHuaweiIDResponse =
        response as authentication.AuthorizationWithHuaweiIDResponse;
      const credential: authentication.AuthorizationWithHuaweiIDCredential | undefined = authResponse.data;
      if (!credential) {
        return this.profileEmpty('未获取到华为账号资料');
      }
      const nick: string = credential.nickName ?? '';
      const avatar: string = credential.avatarUri ?? '';
      return { ok: true, nickName: nick, avatarUri: avatar, message: '已获取华为账号资料' };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const code: number = err && err.code !== undefined ? err.code : 0;
      hilog.warn(DOMAIN, TAG, 'profile scope unavailable: code=%{public}d', code);
      return this.profileEmpty(describeHuaweiAuthError(code));
    }
  }

  /**
   * 撤销授权（createCancelAuthorizationRequest）：解除用户授予本应用的用户信息访问权限。
   * 注意：撤销授权不等于退出华为账号；退出登录仅清本地会话。
   */
  async cancelAuthorization(context: common.UIAbilityContext): Promise<HuaweiOpResult> {
    try {
      const provider: authentication.HuaweiIDProvider = new authentication.HuaweiIDProvider();
      const request: authentication.CancelAuthorizationRequest = provider.createCancelAuthorizationRequest();
      request.state = util.generateRandomUUID(false);
      const controller: authentication.AuthenticationController =
        new authentication.AuthenticationController(context);
      await controller.executeRequest(request);
      hilog.info(DOMAIN, TAG, 'Huawei account authorization cancelled');
      return { ok: true, message: '已撤销华为账号授权' };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const code: number = err && err.code !== undefined ? err.code : 0;
      hilog.warn(DOMAIN, TAG, 'cancelAuthorization failed: code=%{public}d', code);
      return { ok: false, message: describeHuaweiAuthError(code) };
    }
  }

  /** UnionID 脱敏展示：前 4 + **** + 后 4 */
  maskId(id: string): string {
    if (id.length === 0) {
      return '未获取';
    }
    if (id.length <= 8) {
      return '****';
    }
    return id.substring(0, 4) + '****' + id.substring(id.length - 4);
  }

  private loginFail(message: string): HuaweiLoginResult {
    return { ok: false, unionID: '', openID: '', nickName: '', avatarUri: '', message: message };
  }

  private profileEmpty(message: string): HuaweiProfileResult {
    return { ok: false, nickName: '', avatarUri: '', message: message };
  }
}