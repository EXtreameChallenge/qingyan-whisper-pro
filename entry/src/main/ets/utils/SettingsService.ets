import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0001;
const TAG = 'SettingsService';

/**
 * 安静时段配置
 */
export interface QuietHoursConfig {
  enabled: boolean;
  start: number;
  end: number;
}

/**
 * AI API配置
 */
export interface ApiConfig {
  enabled: boolean;
  baseUrl: string;
  apiKey: string;
  model: string;
}

export class SettingsService {
  private static instance: SettingsService | null = null;
  private pref: preferences.Preferences | null = null;

  private constructor() {}

  static getInstance(): SettingsService {
    if (!SettingsService.instance) {
      SettingsService.instance = new SettingsService();
    }
    return SettingsService.instance;
  }

  // P0-01（TASK-P0-01-APP-SELECTION-IMPLEMENT-001）：形参放宽为 common.Context——
  // 通知订阅扩展进程仅能提供 ExtensionContext，底层 preferences.getPreferences 本就接受
  // Context 基类型（与 NotificationListenerService.ensureReady(context: common.Context) 同先例）；
  // 纯类型放宽，UIAbility 调用方不受影响，默认值与行为零变化。
  async init(context: common.Context): Promise<void> {
    this.pref = await preferences.getPreferences(context, 'settings');
  }

  async setEnabledApps(apps: string[]): Promise<void> {
    if (!this.pref) {
      throw new Error('Settings not initialized');
    }
    await this.pref.put('enabled_apps', JSON.stringify(apps));
    await this.pref.flush();
  }

  async getEnabledApps(): Promise<string[]> {
    const fallback: string[] = ['com.tencent.mm', 'com.tencent.mobileqq'];
    if (!this.pref) {
      return fallback;
    }
    const raw = await this.pref.get('enabled_apps', '["com.tencent.mm", "com.tencent.mobileqq"]') as string;
    return this.parseStringArray(raw, fallback);
  }

  /** 解析 preferences 中持久化的字符串数组；脏数据回退默认值并记 HiLog，不向上抛出 */
  private parseStringArray(raw: string, fallback: string[]): string[] {
    try {
      const parsed: string[] = JSON.parse(raw) as string[];
      if (Array.isArray(parsed)) {
        return parsed;
      }
      hilog.error(DOMAIN, TAG, 'Stored value is not an array, use fallback');
      return fallback;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Parse stored array failed, use fallback: %{public}s', String(error));
      return fallback;
    }
  }

  async setQuietHours(enabled: boolean, startHour: number, endHour: number): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('quiet_hours_enabled', enabled);
    await this.pref.put('quiet_start', startHour);
    await this.pref.put('quiet_end', endHour);
    await this.pref.flush();
  }

  async getQuietHours(): Promise<QuietHoursConfig> {
    if (!this.pref) {
      const defaultConfig: QuietHoursConfig = {
        enabled: false,
        start: 22,
        end: 8
      };
      return defaultConfig;
    }
    const enabled = await this.pref.get('quiet_hours_enabled', false) as boolean;
    const start = await this.pref.get('quiet_start', 22) as number;
    const end = await this.pref.get('quiet_end', 8) as number;

    const config: QuietHoursConfig = {
      enabled: enabled,
      start: start,
      end: end
    };
    return config;
  }

  /**
   * W3（TASK-APPREVIEW-FIX-20261209-W3）：上架简化版已整体剥离第三方大模型联网能力。
   * 配置恒为关闭、端点与模型字段留空；包内不再携带任何第三方大模型默认端点字符串。
   * 保留接口形状以兼容既有调用面，调用方按未配置走本地规则兜底。
   */
  async getApiConfig(): Promise<ApiConfig> {
    const emptyConfig: ApiConfig = {
      enabled: false,
      baseUrl: '',
      apiKey: '',
      model: ''
    };
    return emptyConfig;
  }

  async setApiConfig(config: ApiConfig): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('api_enabled', config.enabled);
    await this.pref.put('api_base_url', config.baseUrl);
    await this.pref.put('api_key', config.apiKey);
    await this.pref.put('api_model', config.model);
    await this.pref.flush();
  }

  async isInQuietHour(): Promise<boolean> {
    const quietHours = await this.getQuietHours();
    if (!quietHours.enabled) {
      return false;
    }
    const hour = new Date().getHours();
    if (quietHours.start > quietHours.end) {
      // 跨午夜，如22:00-08:00
      return hour >= quietHours.start || hour < quietHours.end;
    } else {
      // 不跨午夜，如09:00-17:00
      return hour >= quietHours.start && hour < quietHours.end;
    }
  }

  /**
   * C18（R17-B）：主题模式。取值 system / light / dark，默认 system。
   */
  async getThemeMode(): Promise<string> {
    if (!this.pref) {
      return 'system';
    }
    const mode = await this.pref.get('theme_mode', 'system') as string;
    return mode;
  }

  async setThemeMode(mode: string): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('theme_mode', mode);
    await this.pref.flush();
  }

  async isFirstLaunch(): Promise<boolean> {
    if (!this.pref) {
      return true;
    }
    const launched = await this.pref.get('has_launched', false) as boolean;
    return !launched;
  }

  async setLaunched(): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('has_launched', true);
    await this.pref.flush();
  }

  async isNotificationPermissionGranted(): Promise<boolean> {
    try {
      // 真正检测应用的通知权限是否开启
      const enabled = await notificationManager.isNotificationEnabled();
      // 同时也检查本地记录的通知监听权限状态
      const listenerGranted = this.pref ? await this.pref.get('notification_listener_granted', false) as boolean : false;
      return enabled && listenerGranted;
    } catch (error) {
      hilog.error(0x0001, 'SettingsService', 'Check notification permission failed: %{public}s', JSON.stringify(error));
      return false;
    }
  }

  async setNotificationPermissionGranted(granted: boolean): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('notification_listener_granted', granted);
    await this.pref.flush();
  }

  async getWhitelistKeywords(): Promise<string[]> {
    const fallback: string[] = ['@所有人', '紧急', '重要', '通知'];
    if (!this.pref) {
      return fallback;
    }
    const raw = await this.pref.get('whitelist_keywords', '["@所有人", "紧急", "重要", "通知"]') as string;
    return this.parseStringArray(raw, fallback);
  }

  async setWhitelistKeywords(keywords: string[]): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('whitelist_keywords', JSON.stringify(keywords));
    await this.pref.flush();
  }

  async getBlacklistKeywords(): Promise<string[]> {
    const fallback: string[] = ['[微信红包]', '[QQ红包]', '[动画表情]', '[图片]', '[语音]'];
    if (!this.pref) {
      return fallback;
    }
    const raw = await this.pref.get('blacklist_keywords', '["[微信红包]", "[QQ红包]", "[动画表情]", "[图片]", "[语音]"]') as string;
    return this.parseStringArray(raw, fallback);
  }

  async setBlacklistKeywords(keywords: string[]): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('blacklist_keywords', JSON.stringify(keywords));
    await this.pref.flush();
  }

  /** 早报关闭状态按天持久化：关闭后当天不再弹出 */
  async getBriefDismissedDate(): Promise<string> {
    if (!this.pref) {
      return '';
    }
    return await this.pref.get('brief_dismissed_date', '') as string;
  }

  async setBriefDismissedDate(date: string): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put('brief_dismissed_date', date);
    await this.pref.flush();
  }
}
