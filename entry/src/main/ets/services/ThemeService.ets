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
 * V7 B0：6 → 7。
 * 一次性把旧紫系 id（hearthly/lavender/grape/mist/clay）及未知值映射为 canonical 8 套 id，
 * 旧 ocean/sunset/forest 已直接对应 canonical 主题；未知或空 id 回落 violet。
 */
const SCHEMA_VER: number = 7;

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
   * V7 一次性迁移：schema < 7 时把旧 preset_id 按 Themes.byId 映射写回 canonical id。
   * 例如 hearthly/grape → violet、lavender → indigo、mist → ocean、clay → sunset，
   * ocean/sunset/forest 等 canonical id 保持自身，未知或空值写为 violet。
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
      const raw: string = await this.pref.get(KEY_PRESET, '') as string;
      const canonical: ThemePalette = Themes.byId(raw);
      await this.pref.put(KEY_PRESET, canonical.id);
      await this.pref.put(KEY_SCHEMA, SCHEMA_VER);
      await this.pref.flush();
    } catch (error) {
      // 迁移失败不影响主流程：读取时仍会经 Themes.byId 映射回落
    }
  }

  /** 读取主题 id；始终经 Themes.byId 归一为 canonical 8 套 id，失败回落 violet */
  async getPresetId(): Promise<string> {
    try {
      if (!this.pref) {
        return Themes.DEFAULT_ID;
      }
      const value: string = await this.pref.get(KEY_PRESET, Themes.DEFAULT_ID) as string;
      return Themes.byId(value).id;
    } catch (error) {
      return Themes.DEFAULT_ID;
    }
  }

  async setPresetId(id: string): Promise<void> {
    if (!this.pref) {
      return;
    }
    const canonicalId: string = Themes.byId(id).id;
    await this.pref.put(KEY_PRESET, canonicalId);
    await this.pref.flush();
  }

  /** 便捷：直接拿到调色板 */
  async getPalette(): Promise<ThemePalette> {
    const id: string = await this.getPresetId();
    return Themes.byId(id);
  }
}
