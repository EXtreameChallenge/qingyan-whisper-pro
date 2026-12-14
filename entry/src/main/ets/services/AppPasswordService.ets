import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0008;
const TAG = 'AppPasswordService';

/**
 * R24（真机 D1 修复）：应用锁的密码兜底。
 *
 * ⚠️ 存储红线：**绝不用 Preferences 存密码**。
 * Preferences 是明文 XML/JSON，root 或备份提取即可读出。
 * 这里用 Asset Store Kit（`@ohos.security.asset`）——系统级密钥库，
 * 数据由系统加密托管，三方应用只能通过别名取回自己的条目。
 *
 * 存的是 **salt(16B) + SHA-256(salt ‖ password)(32B) = 48B**，不存明文：
 *  - 加盐：防彩虹表；同一密码在不同设备/不同次设置得到不同摘要
 *  - 单轮 SHA-256 对 4–6 位数字密码的暴力破解防护有限（10^6 空间秒级可枚举），
 *    但本场景攻击者需先拿到设备上的加密 Asset 条目，且输错次数受 UI 层限制；
 *    若将来要提高强度，应换 PBKDF2/scrypt 并加大迭代次数（记录在报告"未做"项）。
 */
const ALIAS: string = 'qingyan_app_lock_pwd_v1';
const SALT_LEN: number = 16;
const HASH_LEN: number = 32;
/** 4–6 位数字 */
const MIN_LEN: number = 4;
const MAX_LEN: number = 6;

export class AppPasswordService {
  private static instance: AppPasswordService | null = null;

  static getInstance(): AppPasswordService {
    if (AppPasswordService.instance === null) {
      AppPasswordService.instance = new AppPasswordService();
    }
    return AppPasswordService.instance;
  }

  /** 密码格式校验：4–6 位纯数字。UI 层应先调它给出即时提示 */
  isValidFormat(pwd: string): boolean {
    if (pwd.length < MIN_LEN || pwd.length > MAX_LEN) {
      return false;
    }
    return /^[0-9]+$/.test(pwd);
  }

  /** 是否已设置过密码（决定锁屏时能否提供「使用密码」入口） */
  async hasPassword(): Promise<boolean> {
    const secret: Uint8Array | null = await this.readSecret();
    return secret !== null && secret.length === SALT_LEN + HASH_LEN;
  }

  /** 设置/覆盖密码。已存在则先删后加（Asset 的 add 对重复别名会报错） */
  async setPassword(pwd: string): Promise<void> {
    if (!this.isValidFormat(pwd)) {
      throw new Error('密码需为 4–6 位数字');
    }
    const salt: Uint8Array = this.randomBytes(SALT_LEN);
    const hash: Uint8Array = await this.sha256(this.concat(salt, this.encode(pwd)));
    const secret: Uint8Array = this.concat(salt, hash);

    await this.removeSecret();

    try {
      const attr: asset.AssetMap = new Map();
      attr.set(asset.Tag.SECRET, secret);
      attr.set(asset.Tag.ALIAS, this.encode(ALIAS));
      // 首次解锁后即可读：应用锁要在开机后未解锁屏幕前也能用，
      // 因此不能用 DEVICE_POWERED_ON（那要求设备已解锁屏幕）。
      attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
      attr.set(asset.Tag.DATA_LABEL_NORMAL_1, this.encode('applock-pwd'));
      await asset.add(attr);
      hilog.info(DOMAIN, TAG, 'password set (len=%{public}d)', secret.length);
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'asset.add failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      throw new Error('密码保存失败（' + err.code + '）');
    }
  }

  /** 校验密码。未设置过密码时返回 false（调用方应引导去设置） */
  async verifyPassword(pwd: string): Promise<boolean> {
    if (!this.isValidFormat(pwd)) {
      return false;
    }
    const secret: Uint8Array | null = await this.readSecret();
    if (secret === null || secret.length !== SALT_LEN + HASH_LEN) {
      return false;
    }
    const salt: Uint8Array = secret.subarray(0, SALT_LEN);
    const stored: Uint8Array = secret.subarray(SALT_LEN, SALT_LEN + HASH_LEN);
    const computed: Uint8Array = await this.sha256(this.concat(salt, this.encode(pwd)));
    return this.equalConstantTime(stored, computed);
  }

  /** 清除密码（关闭应用锁或用户主动重置时） */
  async clearPassword(): Promise<void> {
    await this.removeSecret();
    hilog.info(DOMAIN, TAG, 'password cleared');
  }

  // ===== 内部实现 =====

  private async readSecret(): Promise<Uint8Array | null> {
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, this.encode(ALIAS));
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const results: asset.AssetMap[] = await asset.query(query);
      if (results.length === 0) {
        return null;
      }
      const raw: asset.Value | undefined = results[0].get(asset.Tag.SECRET);
      if (raw === undefined || raw === null) {
        return null;
      }
      return raw as Uint8Array;
    } catch (error) {
      // 未设置过密码时 query 会抛 NOT_FOUND，这里视为"无密码"而不是错误
      const err = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'asset.query no entry: code=%{public}d', err.code);
      return null;
    }
  }

  private async removeSecret(): Promise<void> {
    try {
      const rm: asset.AssetMap = new Map();
      rm.set(asset.Tag.ALIAS, this.encode(ALIAS));
      await asset.remove(rm);
    } catch (error) {
      // 不存在时删除会抛 NOT_FOUND，属预期
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'asset.remove skip: code=%{public}d', err.code);
    }
  }

  private encode(text: string): Uint8Array {
    const encoder: util.TextEncoder = new util.TextEncoder();
    return encoder.encodeInto(text);
  }

  private randomBytes(len: number): Uint8Array {
    const rand: cryptoFramework.Random = cryptoFramework.createRandom();
    const blob: cryptoFramework.DataBlob = rand.generateRandomSync(len);
    return blob.data;
  }

  private async sha256(data: Uint8Array): Promise<Uint8Array> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const blob: cryptoFramework.DataBlob = { data: data };
    await md.update(blob);
    const digest: cryptoFramework.DataBlob = await md.digest();
    return digest.data;
  }

  private concat(a: Uint8Array, b: Uint8Array): Uint8Array {
    const out: Uint8Array = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }

  /** 定长比较：避免按字节提前返回带来的时序侧信道 */
  private equalConstantTime(a: Uint8Array, b: Uint8Array): boolean {
    if (a.length !== b.length) {
      return false;
    }
    let diff: number = 0;
    for (let i = 0; i < a.length; i++) {
      diff = diff | (a[i] ^ b[i]);
    }
    return diff === 0;
  }
}
