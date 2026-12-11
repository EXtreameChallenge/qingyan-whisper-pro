import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'ClipboardService';
const STORE_STATE: string = 'clipboard_state';
const KEY_LAST_FP: string = 'last_fp';
const KEY_SNOOZE_UNTIL: string = 'snooze_until';

/** 触发提炼的最小长度：任务书执行口径「必须大于 15 个字符」→ 长度 ≤15 一律不弹 */
export const CLIP_MIN_LENGTH: number = 15;
/** 单次最多带入的字符数，防止超长文本灌爆输入框与请求体 */
const CLIP_MAX_LENGTH: number = 1000;
/** 用户点「忽略」后的静默时长 */
const SNOOZE_MS: number = 5 * 60 * 1000;

export interface ClipProbeResult {
  found: boolean;
  text: string;
  /** 未命中的原因，用于日志与报告取证（hit / empty / not-text / too-short / duplicate / denied） */
  reason: string;
}

/**
 * R20-CLIPBOARD-SENSE-001：前台剪贴板智能感知。
 *
 * 平台约束（全部为实测结论，不做乐观假设）：
 * 1. `SystemPasteboard.getData()` 自 API 12 起标注 `@permission ohos.permission.READ_PASTEBOARD`，
 *    该权限为 **system_basic + user_grant**，普通三方应用**无法申请**。未授权时 `getData()`
 *    **不抛错**，而是返回不含文本的 PasteData（`getPrimaryText()` 为 undefined），日志表现为
 *    `probe raw length=-1`。→ 「静默读取剪贴板正文」在本平台**不成立**。
 * 2. 但 `hasData()` / `hasDataSync()`（无 @permission 标注）**可信地**反映「剪贴板里有没有内容」：
 *    实测客户机内部 `clearData()` 之后二者由 true → false（双向验证通过）。
 *    → 因此本服务可以先「问有没有」，再决定要不要打扰用户，而不是每次切前台都无脑弹卡。
 * 3. 正文只能由官方安全控件 `PasteButton` 由用户点按换取一次性授权后读取。
 *
 * 隐私与去重：只持久化「长度 + FNV-1a 哈希」指纹，**不落盘原文**。
 */
export class ClipboardService {
  private static instance: ClipboardService | null = null;
  private pref: preferences.Preferences | null = null;
  private lastFp: string = '';
  private inited: boolean = false;

  private constructor() {}

  static getInstance(): ClipboardService {
    if (!ClipboardService.instance) {
      ClipboardService.instance = new ClipboardService();
    }
    return ClipboardService.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (this.inited) {
      return;
    }
    try {
      this.pref = await preferences.getPreferences(context, STORE_STATE);
      this.lastFp = await this.pref.get(KEY_LAST_FP, '') as string;
      this.inited = true;
      hilog.info(DOMAIN, TAG, 'Clipboard service ready, lastFp=%{public}s', this.lastFp);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'init failed: %{public}s', String(error));
    }
  }

  /**
   * 剪贴板里是否有内容（不读正文、不需要任何权限）。
   * 实测：客户机 `clearData()` 后由 true → false，可信。
   * 异常时保守返回 true（宁可多问一次，也不要静默丢掉功能），并记日志以便追查。
   */
  async hasContent(): Promise<boolean> {
    try {
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      const has: boolean = await board.hasData();
      hilog.info(DOMAIN, TAG, 'hasContent=%{public}s', String(has));
      return has;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'hasContent failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return true;
    }
  }

  /** 轻量指纹：长度 + FNV-1a 32 位散列，足以区分群消息且不落盘原文 */
  private fingerprint(text: string): string {
    let hash: number = 0x811c9dc5;
    for (let i = 0; i < text.length; i++) {
      hash = hash ^ text.charCodeAt(i);
      // FNV 质数 16777619，用位运算保持在 32 位内
      hash = (hash + ((hash << 1) + (hash << 4) + (hash << 7) + (hash << 8) + (hash << 24))) >>> 0;
    }
    return text.length.toString() + ':' + hash.toString();
  }

  /**
   * 尝试读取剪贴板正文并判定是否值得提炼。
   * 命中后立即记录指纹，保证同一段文本不会因多次读取而重复弹卡。
   */
  async probe(): Promise<ClipProbeResult> {
    try {
      const systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      hilog.info(DOMAIN, TAG, 'probe begin');
      const data: pasteboard.PasteData = await systemPasteboard.getData();
      // 实测（模拟器 API 26）：PasteData.getMimeTypes() 可能返回 undefined，
      // 对返回值做 indexOf 会抛 "Cannot read property indexOf of undefined"，
      // 进而把「我方判断缺陷」误报成「用户拒绝授权」。故只以 getPrimaryText() 为准。
      let text: string = '';
      try {
        text = data.getPrimaryText();
      } catch (inner) {
        hilog.warn(DOMAIN, TAG, 'getPrimaryText failed: %{public}s', String(inner));
        return { found: false, text: '', reason: 'not-text' };
      }
      const rawLen: number = (text === undefined || text === null) ? -1 : text.length;
      hilog.info(DOMAIN, TAG, 'probe raw length=%{public}d', rawLen);
      if (rawLen <= 0) {
        // 无读取权限时的典型表现：不抛错，但没有文本
        return { found: false, text: '', reason: 'not-text' };
      }
      text = text.trim();
      if (text.length <= CLIP_MIN_LENGTH) {
        hilog.info(DOMAIN, TAG, 'Clipboard skipped: too-short length=%{public}d', text.length);
        return { found: false, text: '', reason: 'too-short' };
      }
      const fp: string = this.fingerprint(text);
      if (fp === this.lastFp) {
        hilog.info(DOMAIN, TAG, 'Clipboard skipped: duplicate fp=%{public}s', fp);
        return { found: false, text: '', reason: 'duplicate' };
      }
      this.lastFp = fp;
      await this.persist(KEY_LAST_FP, fp);
      const clipped: string = text.length > CLIP_MAX_LENGTH ? text.substring(0, CLIP_MAX_LENGTH) : text;
      hilog.info(DOMAIN, TAG, 'Clipboard hit: length=%{public}d', clipped.length);
      return { found: true, text: clipped, reason: 'hit' };
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'Read clipboard denied/failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return { found: false, text: '', reason: 'denied:' + err.code };
    }
  }

  /** 用户选择「忽略」时也记录指纹，避免同一段文本反复打扰 */
  async dismiss(text: string): Promise<void> {
    await this.snooze();
    if (text.length === 0) {
      return;
    }
    const fp: string = this.fingerprint(text);
    if (fp === this.lastFp) {
      return;
    }
    this.lastFp = fp;
    await this.persist(KEY_LAST_FP, fp);
  }

  /** 进入静默期（点「忽略」时调用） */
  async snooze(): Promise<void> {
    await this.persist(KEY_SNOOZE_UNTIL, (Date.now() + SNOOZE_MS).toString());
  }

  /** 静默期剩余毫秒数，≤0 表示可以打扰 */
  async snoozedLeft(): Promise<number> {
    if (!this.pref) {
      return 0;
    }
    try {
      const raw: string = await this.pref.get(KEY_SNOOZE_UNTIL, '0') as string;
      const until: number = parseInt(raw, 10);
      if (isNaN(until)) {
        return 0;
      }
      return until - Date.now();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'snoozedLeft failed: %{public}s', String(error));
      return 0;
    }
  }

  private async persist(key: string, value: string): Promise<void> {
    if (!this.pref) {
      return;
    }
    try {
      await this.pref.put(key, value);
      await this.pref.flush();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'persist %{public}s failed: %{public}s', key, String(error));
    }
  }
}
