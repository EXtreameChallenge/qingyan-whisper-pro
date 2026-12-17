import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0001;
const TAG = 'PrivacyConsent';
const STORE: string = 'privacy_consent';
const KEY_CONSENTED: string = 'consented';
const KEY_CONSENT_TIME: string = 'consent_time';
const KEY_POLICY_VERSION: string = 'policy_version';

/** 当前包内隐私政策版本号；政策正文修订时同步升级（2.3.0：新增华为账号登录与联网说明） */
export const PRIVACY_POLICY_VERSION: string = '1.1';
/** 政策正文更新日期（YYYY-MM-DD） */
export const PRIVACY_POLICY_UPDATED_DATE: string = '2026-12-17';

export interface ConsentInfo {
  consented: boolean;
  consentTime: number;
  policyVersion: string;
}

/**
 * TASK-APPREVIEW-FIX-20261209-W2：隐私同意状态持久化。
 *
 * 独立 preferences 文件（privacy_consent），不复用 SettingsService 的键空间。
 * 落盘内容：consented（是否明示同意）、consent_time（同意时间 epoch 毫秒）、
 * policy_version（同意时政策版本号）。
 *
 * REJECT2-D：同意职责已移交 AGC 平台隐私托管，包内不再调用 saveConsent /
 * isConsented / getConsentInfo（无消费方，保留类与方法以备回溯）；本文件仅
 * PRIVACY_POLICY_VERSION / PRIVACY_POLICY_UPDATED_DATE 常量仍被政策页引用。
 */
export class PrivacyConsentService {
  private static instance: PrivacyConsentService | null = null;
  private pref: preferences.Preferences | null = null;

  private constructor() {}

  static getInstance(): PrivacyConsentService {
    if (!PrivacyConsentService.instance) {
      PrivacyConsentService.instance = new PrivacyConsentService();
    }
    return PrivacyConsentService.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (this.pref) {
      return;
    }
    try {
      this.pref = await preferences.getPreferences(context, STORE);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'init failed: %{public}s', String(error));
    }
  }

  /** 是否已明示同意（未初始化或读取失败时保守返回 false） */
  async isConsented(): Promise<boolean> {
    const info = await this.getConsentInfo();
    return info.consented;
  }

  async getConsentInfo(): Promise<ConsentInfo> {
    if (!this.pref) {
      return { consented: false, consentTime: 0, policyVersion: '' };
    }
    try {
      const consented = await this.pref.get(KEY_CONSENTED, false) as boolean;
      const consentTime = await this.pref.get(KEY_CONSENT_TIME, 0) as number;
      const policyVersion = await this.pref.get(KEY_POLICY_VERSION, '') as string;
      return { consented: consented, consentTime: consentTime, policyVersion: policyVersion };
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'read consent failed: %{public}s', String(error));
      return { consented: false, consentTime: 0, policyVersion: '' };
    }
  }

  /** 记录明示同意：同意时间 + 当前政策版本号一并落盘 */
  async saveConsent(): Promise<ConsentInfo> {
    const info: ConsentInfo = {
      consented: true,
      consentTime: Date.now(),
      policyVersion: PRIVACY_POLICY_VERSION
    };
    if (!this.pref) {
      return info;
    }
    try {
      await this.pref.put(KEY_CONSENTED, info.consented);
      await this.pref.put(KEY_CONSENT_TIME, info.consentTime);
      await this.pref.put(KEY_POLICY_VERSION, info.policyVersion);
      await this.pref.flush();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'save consent failed: %{public}s', String(error));
    }
    return info;
  }
}
