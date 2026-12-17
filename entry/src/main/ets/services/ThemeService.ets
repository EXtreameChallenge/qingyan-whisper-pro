import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { emitter } from '@kit.BasicServicesKit';
import { Themes, ThemePalette } from '../constants/DesignTokens';

const STORE: string = 'theme_style';
const KEY_PRESET: string = 'preset_id';
/** R21-DS：主题表结构版本。用于一次性迁移，避免老安装继续用旧品牌色。 */
const KEY_SCHEMA: string = 'schema_ver';
/**
 * W1：5 → 6。
 *
 * 主题注册表由单一品牌紫放开为六套（Themes.ALL）。本版本只做一次合法性归一：
 * 旧安装里持久化的 preset_id 若不在当前注册表内（含历史 ocean/sunset/forest），
 * 回落到默认主题 hearthly；合法 id 保持不变。迁移只跑一次，之后用户选择照常尊重。
 */
const SCHEMA_VER: number = 6;

/**
 * R22-FINAL：明暗档变化广播事件号。
 *
 * 为什么需要：`isDark`/`tone` 这类「明暗档字符串色」是页面运行时状态，
 * 不随 $r() 资源自动反转。系统深浅色切换（或 setColorMode 强制切换）后，
 * 若页面不重读 colorMode，就会出现「$r() 文字已反转、tone 渐变仍旧档」的
 * 浅底浅字事故（R22 深色复检实测踩中）。
 * 约定与 APP_LOCK_EVENT_ID=4201 / CLIPBOARD_PROBE_EVENT_ID=4202 同族。
 */
export const COLOR_MODE_EVENT_ID: number = 4203;

/**
 * R22-FINAL：同步读取当前生效的明暗档。
 * 读取失败一律回落浅色（保守值，与既有各页 catch 分支口径一致）。
 */
export function readIsDarkSync(context: common.Context): boolean {
  try {
    const cfg = context.resourceManager.getConfigurationSync();
    return cfg.colorMode === resourceManager.ColorMode.DARK;
  } catch (error) {
    return false;
  }
}

/** R22-FINAL：广播明暗档可能已变化（订阅方自行重读，事件不带负载）。 */
export function notifyColorModeChanged(): void {
  try {
    emitter.emit({ eventId: COLOR_MODE_EVENT_ID });
  } catch (error) {
    // 广播失败不影响业务链路
  }
}

/**
 * R19 阶段二：主题预设持久化。
 *
 * 为什么不复用 SettingsService：本任务允许新增独立 service，而不允许改动既有业务/设置实现；
 * 主题是纯展示态，单独一个 preferences 文件（theme_style）即可，互不污染。
 */
export class ThemeService {
  private static instance: ThemeService | null = null;
  private pref: preferences.Preferences | null = null;

  private constructor() {}

  static getInstance(): ThemeService {
    if (!ThemeService.instance) {
      ThemeService.instance = new ThemeService();
    }
    return ThemeService.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (!this.pref) {
      this.pref = await preferences.getPreferences(context, STORE);
    }
    await this.migrateIfNeeded();
  }

  /**
   * W1 一次性迁移：把旧 preset_id 归一到当前注册表。
   *
   * 历史安装可能存着 ocean/sunset/forest 等已下线 id，或空值；
   * 这里只把「不在 Themes.ALL 内」的 id 回落到默认主题，合法选择不覆盖。
   */
  private async migrateIfNeeded(): Promise<void> {
    if (!this.pref) {
      return;
    }
    try {
      const ver: number = await this.pref.get(KEY_SCHEMA, 0) as number;
      if (ver >= SCHEMA_VER) {
        return;
      }
      const cur: string = await this.pref.get(KEY_PRESET, '') as string;
      const matched: ThemePalette = Themes.byId(cur);
      if (cur.length === 0 || matched.id !== cur) {
        await this.pref.put(KEY_PRESET, Themes.DEFAULT_ID);
      }
      await this.pref.put(KEY_SCHEMA, SCHEMA_VER);
      await this.pref.flush();
    } catch (error) {
      // 迁移失败不影响主流程：读取时仍会落到 Themes.DEFAULT_ID
    }
  }

  /** 读取主题 id；未初始化或读失败一律回落默认主题（不抛错） */
  async getPresetId(): Promise<string> {
    try {
      if (!this.pref) {
        return Themes.DEFAULT_ID;
      }
      const value: string = await this.pref.get(KEY_PRESET, Themes.DEFAULT_ID) as string;
      return value.length > 0 ? value : Themes.DEFAULT_ID;
    } catch (error) {
      return Themes.DEFAULT_ID;
    }
  }

  async setPresetId(id: string): Promise<void> {
    if (!this.pref) {
      return;
    }
    await this.pref.put(KEY_PRESET, id);
    await this.pref.flush();
  }

  /** 便捷：直接拿到调色板 */
  async getPalette(): Promise<ThemePalette> {
    const id: string = await this.getPresetId();
    return Themes.byId(id);
  }
}
