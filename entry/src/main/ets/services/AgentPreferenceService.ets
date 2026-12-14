import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const STORE: string = 'agent_pref';
const KEY_EXTRACT_PREF: string = 'extract_pref';
const KEY_APP_LOCK: string = 'app_lock';

/**
 * Agent 偏好记忆（用户自定义提炼规则）。
 * 独立 preferences 文件，不改动既有 SettingsService。
 * 提供同步缓存读取，供请求构造（规则词表拼接）在同步路径中使用。
 */
export class AgentPreferenceService {
  private static instance: AgentPreferenceService | null = null;
  private pref: preferences.Preferences | null = null;
  /** 同步缓存：保存/加载后立即更新，供同步读取 */
  private cachedPref: string = '';
  /** 应用锁开关同步缓存（仅恢复第一批「应用锁」功能所需，不含登录态字段） */
  private cachedLock: boolean = false;

  private constructor() {}

  static getInstance(): AgentPreferenceService {
    if (!AgentPreferenceService.instance) {
      AgentPreferenceService.instance = new AgentPreferenceService();
    }
    return AgentPreferenceService.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (!this.pref) {
      this.pref = await preferences.getPreferences(context, STORE);
      this.cachedPref = await this.pref.get(KEY_EXTRACT_PREF, '') as string;
      this.cachedLock = await this.pref.get(KEY_APP_LOCK, false) as boolean;
    }
  }

  /** 同步读取（规则词表拼接路径用） */
  getExtractPrefSync(): string {
    return this.cachedPref;
  }

  /** 应用锁开关同步读取（AppLockService 前台裁决同步路径用） */
  isAppLockSync(): boolean {
    return this.cachedLock;
  }

  async isAppLockEnabled(): Promise<boolean> {
    return this.cachedLock;
  }

  async setAppLock(enabled: boolean): Promise<void> {
    this.cachedLock = enabled;
    if (this.pref) {
      await this.pref.put(KEY_APP_LOCK, enabled);
      await this.pref.flush();
    }
  }

  async getExtractPref(): Promise<string> {
    return this.cachedPref;
  }

  async setExtractPref(value: string): Promise<void> {
    this.cachedPref = value;
    if (this.pref) {
      await this.pref.put(KEY_EXTRACT_PREF, value);
      await this.pref.flush();
    }
  }
}
