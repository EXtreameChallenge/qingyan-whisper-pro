import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { preferences, relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DatabaseHelper } from '../database/DatabaseHelper';

const DOMAIN = 0x0009;
const TAG = 'AccountService';

/** Preferences 文件名 */
const PREF_NAME: string = 'account_store';
/** Preferences 中持久化的当前账号 ID 键 */
const PREF_KEY_CURRENT: string = 'current_account_id';

/** Asset 条目别名前缀（按 accountId 区分） */
const ALIAS_PREFIX: string = 'qingyan_pro_account_';
const SALT_LEN: number = 16;
const HASH_LEN: number = 32;
/** PBKDF2 迭代次数（与官方指南示例一致，合法正整数） */
const PBKDF2_ITERATIONS: number = 10000;
/** 连续失败阈值：达到后锁定 */
const MAX_FAIL: number = 5;
/** 锁定时长：5 分钟 */
const LOCK_DURATION_MS: number = 5 * 60 * 1000;

/** 本地账号档案（凭据摘要不在此表，存 Asset Store） */
export interface LocalAccount {
  accountId: string;
  accountName: string;
  nickname: string;
  createdAt: number;
  lastLoginAt: number;
  failCount: number;
  lockUntil: number;
}

/** 注册 / 登录 / 改密统一返回结果；异常一律收敛为 ok=false，不抛穿 */
export interface AccountResult {
  ok: boolean;
  message: string;
  account: LocalAccount | null;
}

/**
 * 项3：本地账号服务（纯单机，不联网）。
 *
 * 存储分工：
 *  - 账号元数据：relationalStore 表 `local_account`（沿用 DatabaseHelper 的 RDB 实例）；
 *  - 凭据摘要：Asset Store，条目内容为 salt(16B) || PBKDF2|SHA256 派生摘要(32B)，不落明文；
 *  - 当前会话标记：Preferences `current_account_id`；AppStorage 键 `accountLoggedIn` / `accountNickname`。
 *
 * 安全口径：
 *  - 随机盐 16 字节；PBKDF2 迭代 10000、keySize 32；
 *  - 摘要比对为定长常量时间比较，避免时序侧信道；
 *  - 连续失败 5 次锁定 5 分钟；锁定期间不比对密码；
 *  - 日志不打印密码。
 */
export class AccountService {
  private static instance: AccountService | null = null;

  private pref: preferences.Preferences | null = null;
  private current: LocalAccount | null = null;
  private initPromise: Promise<void> | null = null;

  private constructor() {}

  static getInstance(): AccountService {
    if (AccountService.instance === null) {
      AccountService.instance = new AccountService();
    }
    return AccountService.instance;
  }

  /**
   * 初始化：等待 DatabaseHelper 就绪，幂等创建 `local_account` 表，打开 Preferences。
   * 并发调用由 initPromise 串行化，只执行一次。
   */
  init(context: common.Context): Promise<void> {
    if (this.initPromise !== null) {
      return this.initPromise;
    }
    this.initPromise = this.doInit(context);
    return this.initPromise;
  }

  private async doInit(context: common.Context): Promise<void> {
    const db: DatabaseHelper = DatabaseHelper.getInstance()!;
    await db.init(context);
    this.pref = await preferences.getPreferences(context, PREF_NAME);

    const store: relationalStore.RdbStore = db.getStore();
    const createTableSql: string = `
      CREATE TABLE IF NOT EXISTS local_account (
        account_id TEXT PRIMARY KEY,
        account_name TEXT UNIQUE NOT NULL,
        nickname TEXT NOT NULL,
        created_at INTEGER,
        last_login_at INTEGER,
        fail_count INTEGER DEFAULT 0,
        lock_until INTEGER DEFAULT 0
      )
    `;
    await store.executeSql(createTableSql);
    hilog.info(DOMAIN, TAG, 'AccountService initialized');
  }

  /** 内存中的当前账号；未登录返回 null */
  getCurrentAccount(): LocalAccount | null {
    return this.current;
  }

  /** 当前是否已登录（以内存会话为准） */
  isLoggedIn(): boolean {
    return this.current !== null;
  }

  /**
   * 启动时从 Preferences 恢复上次登录的账号到内存与 AppStorage。
   * 记录的账号已不存在（如被清库）则清空会话，不报错。
   */
  async reloginFromStore(): Promise<void> {
    if (this.pref === null) {
      return;
    }
    try {
      const accountId: string = await this.pref.get(PREF_KEY_CURRENT, '') as string;
      if (accountId.length === 0) {
        this.clearSession();
        return;
      }
      const account: LocalAccount | null = await this.queryAccountById(accountId);
      if (account === null) {
        this.clearSession();
        return;
      }
      this.current = account;
      AppStorage.setOrCreate('accountLoggedIn', true);
      AppStorage.setOrCreate('accountNickname', account.nickname);
      hilog.info(DOMAIN, TAG, 'restored session: accountName=%{public}s', account.accountName);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'reloginFromStore failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      this.clearSession();
    }
  }

  /**
   * 注册本地账号并自动登录。
   * 校验规则：账号名 3~20 位字母/数字/下划线；昵称 1~16 非空；密码 6~32 且含字母+数字。
   */
  async register(accountName: string, nickname: string, password: string): Promise<AccountResult> {
    try {
      const name: string = accountName.trim();
      const nick: string = nickname.trim();

      if (!this.isValidAccountName(name)) {
        return this.fail('账号名需为 3~20 位字母、数字或下划线');
      }
      if (nick.length < 1 || nick.length > 16) {
        return this.fail('昵称需为 1~16 个字符');
      }
      if (!this.isValidPassword(password)) {
        return this.fail('密码需为 6~32 位，且同时包含字母和数字');
      }

      const existed: LocalAccount | null = await this.queryAccountByName(name);
      if (existed !== null) {
        return this.fail('该账号名已被注册，请直接登录或更换');
      }

      const accountId: string = this.generateAccountId();
      const salt: Uint8Array = this.randomSalt();
      const hash: Uint8Array = await this.derive(salt, password);
      const secret: Uint8Array = this.concat(salt, hash);
      await this.saveSecret(accountId, secret);

      const now: number = Date.now();
      const account: LocalAccount = {
        accountId: accountId,
        accountName: name,
        nickname: nick,
        createdAt: now,
        lastLoginAt: now,
        failCount: 0,
        lockUntil: 0
      };
      await this.insertAccount(account);

      this.current = account;
      await this.pref!.put(PREF_KEY_CURRENT, accountId);
      await this.pref!.flush();
      AppStorage.setOrCreate('accountLoggedIn', true);
      AppStorage.setOrCreate('accountNickname', nick);
      hilog.info(DOMAIN, TAG, 'registered: accountId=%{public}s', accountId);
      return { ok: true, message: '注册成功，已自动登录', account: account };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'register failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return this.fail('注册失败，请稍后重试');
    }
  }

  /**
   * 登录。锁定期间直接拒绝；密码比对失败累加计数，达到 5 次锁定 5 分钟并清零计数；
   * 成功后清零失败计数、解除锁定、更新最近登录时间并写入会话。
   */
  async login(accountName: string, password: string): Promise<AccountResult> {
    try {
      const name: string = accountName.trim();
      if (name.length === 0) {
        return this.fail('请输入账号名');
      }

      const account: LocalAccount | null = await this.queryAccountByName(name);
      if (account === null) {
        return this.fail('账号不存在，请先注册');
      }

      const now: number = Date.now();
      if (account.lockUntil > now) {
        const remainMin: number = Math.ceil((account.lockUntil - now) / 60000);
        return this.fail(`账号已锁定，请 ${remainMin} 分钟后再试`);
      }

      const secret: Uint8Array | null = await this.readSecret(account.accountId);
      if (secret === null || secret.length !== SALT_LEN + HASH_LEN) {
        return this.fail('凭据数据缺失，请重新注册');
      }
      const salt: Uint8Array = secret.subarray(0, SALT_LEN);
      const stored: Uint8Array = secret.subarray(SALT_LEN, SALT_LEN + HASH_LEN);
      const computed: Uint8Array = await this.derive(salt, password);
      const matched: boolean = this.equalConstantTime(stored, computed);

      if (!matched) {
        const failCount: number = account.failCount + 1;
        let lockUntil: number = account.lockUntil;
        let nextFailCount: number = failCount;
        if (failCount >= MAX_FAIL) {
          lockUntil = now + LOCK_DURATION_MS;
          nextFailCount = 0;
        }
        const updated: LocalAccount = {
          accountId: account.accountId,
          accountName: account.accountName,
          nickname: account.nickname,
          createdAt: account.createdAt,
          lastLoginAt: account.lastLoginAt,
          failCount: nextFailCount,
          lockUntil: lockUntil
        };
        await this.updateAccount(updated);
        if (lockUntil > now) {
          return this.fail(`连续失败 ${MAX_FAIL} 次，账号已锁定 5 分钟`);
        }
        const remain: number = MAX_FAIL - failCount;
        return this.fail(`账号或密码错误，剩余尝试次数 ${remain} 次`);
      }

      const success: LocalAccount = {
        accountId: account.accountId,
        accountName: account.accountName,
        nickname: account.nickname,
        createdAt: account.createdAt,
        lastLoginAt: now,
        failCount: 0,
        lockUntil: 0
      };
      await this.updateAccount(success);
      this.current = success;
      await this.pref!.put(PREF_KEY_CURRENT, success.accountId);
      await this.pref!.flush();
      AppStorage.setOrCreate('accountLoggedIn', true);
      AppStorage.setOrCreate('accountNickname', success.nickname);
      hilog.info(DOMAIN, TAG, 'login success: accountName=%{public}s', success.accountName);
      return { ok: true, message: '登录成功', account: success };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'login failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return this.fail('登录失败，请稍后重试');
    }
  }

  /**
   * 退出登录：清除当前会话标记与 AppStorage，保留账号档案与凭据条目。
   */
  async logout(): Promise<void> {
    try {
      this.current = null;
      if (this.pref !== null) {
        await this.pref.delete(PREF_KEY_CURRENT);
        await this.pref.flush();
      }
      AppStorage.setOrCreate('accountLoggedIn', false);
      AppStorage.setOrCreate('accountNickname', '');
      hilog.info(DOMAIN, TAG, 'logged out');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'logout failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
    }
  }

  /**
   * 修改密码：校验旧密码与新密码强度，生成新盐与新摘要，Asset 先删后加，更新最近登录时间。
   * 失败收敛为 AccountResult，不抛穿。
   */
  async changePassword(oldPassword: string, newPassword: string): Promise<AccountResult> {
    try {
      if (this.current === null) {
        return this.fail('当前未登录');
      }
      if (!this.isValidPassword(newPassword)) {
        return this.fail('新密码需为 6~32 位，且同时包含字母和数字');
      }
      if (oldPassword === newPassword) {
        return this.fail('新密码不能与原密码相同');
      }

      const secret: Uint8Array | null = await this.readSecret(this.current.accountId);
      if (secret === null || secret.length !== SALT_LEN + HASH_LEN) {
        return this.fail('凭据数据缺失，请重新登录后再试');
      }
      const salt: Uint8Array = secret.subarray(0, SALT_LEN);
      const stored: Uint8Array = secret.subarray(SALT_LEN, SALT_LEN + HASH_LEN);
      const computed: Uint8Array = await this.derive(salt, oldPassword);
      const matched: boolean = this.equalConstantTime(stored, computed);
      if (!matched) {
        return this.fail('原密码不正确');
      }

      const newSalt: Uint8Array = this.randomSalt();
      const newHash: Uint8Array = await this.derive(newSalt, newPassword);
      const newSecret: Uint8Array = this.concat(newSalt, newHash);
      await this.removeSecret(this.current.accountId);
      await this.saveSecret(this.current.accountId, newSecret);

      const now: number = Date.now();
      const updated: LocalAccount = {
        accountId: this.current.accountId,
        accountName: this.current.accountName,
        nickname: this.current.nickname,
        createdAt: this.current.createdAt,
        lastLoginAt: now,
        failCount: 0,
        lockUntil: 0
      };
      await this.updateAccount(updated);
      this.current = updated;
      hilog.info(DOMAIN, TAG, 'password changed: accountId=%{public}s', updated.accountId);
      return { ok: true, message: '密码已修改', account: updated };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'changePassword failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return this.fail('修改密码失败，请稍后重试');
    }
  }

  // ===== 内部实现 =====

  private clearSession(): void {
    this.current = null;
    AppStorage.setOrCreate('accountLoggedIn', false);
    AppStorage.setOrCreate('accountNickname', '');
  }

  private fail(message: string): AccountResult {
    const result: AccountResult = { ok: false, message: message, account: null };
    return result;
  }

  private isValidAccountName(name: string): boolean {
    if (name.length < 3 || name.length > 20) {
      return false;
    }
    return /^[A-Za-z0-9_]+$/.test(name);
  }

  private isValidPassword(pwd: string): boolean {
    if (pwd.length < 6 || pwd.length > 32) {
      return false;
    }
    const hasLetter: boolean = /[A-Za-z]/.test(pwd);
    const hasDigit: boolean = /[0-9]/.test(pwd);
    return hasLetter && hasDigit;
  }

  private encode(text: string): Uint8Array {
    const encoder: util.TextEncoder = new util.TextEncoder();
    return encoder.encodeInto(text);
  }

  private randomSalt(): Uint8Array {
    const rand: cryptoFramework.Random = cryptoFramework.createRandom();
    const blob: cryptoFramework.DataBlob = rand.generateRandomSync(SALT_LEN);
    return blob.data;
  }

  private generateAccountId(): string {
    const rand: cryptoFramework.Random = cryptoFramework.createRandom();
    const blob: cryptoFramework.DataBlob = rand.generateRandomSync(16);
    const bytes: Uint8Array = blob.data;
    let hex: string = '';
    for (let i = 0; i < bytes.length; i++) {
      const part: string = bytes[i].toString(16);
      hex = hex + (part.length === 1 ? '0' + part : part);
    }
    return hex;
  }

  private async derive(salt: Uint8Array, password: string): Promise<Uint8Array> {
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: password,
      salt: salt,
      iterations: PBKDF2_ITERATIONS,
      keySize: HASH_LEN
    };
    const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const secret: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
    return secret.data;
  }

  private async saveSecret(accountId: string, secret: Uint8Array): Promise<void> {
    const attr: asset.AssetMap = new Map();
    attr.set(asset.Tag.SECRET, secret);
    attr.set(asset.Tag.ALIAS, this.encode(ALIAS_PREFIX + accountId));
    attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    attr.set(asset.Tag.DATA_LABEL_NORMAL_1, this.encode('local-account'));
    await asset.add(attr);
  }

  private async readSecret(accountId: string): Promise<Uint8Array | null> {
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, this.encode(ALIAS_PREFIX + accountId));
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
      const err: BusinessError = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'asset.query no entry: code=%{public}d', err.code);
      return null;
    }
  }

  private async removeSecret(accountId: string): Promise<void> {
    try {
      const rm: asset.AssetMap = new Map();
      rm.set(asset.Tag.ALIAS, this.encode(ALIAS_PREFIX + accountId));
      await asset.remove(rm);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'asset.remove skip: code=%{public}d', err.code);
    }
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

  private async queryAccountByName(name: string): Promise<LocalAccount | null> {
    const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
    const result: relationalStore.ResultSet = await store.querySql(
      'SELECT account_id, account_name, nickname, created_at, last_login_at, fail_count, lock_until FROM local_account WHERE account_name = ?',
      [name]
    );
    try {
      if (!result.goToFirstRow()) {
        return null;
      }
      return this.rowToAccount(result);
    } finally {
      result.close();
    }
  }

  private async queryAccountById(accountId: string): Promise<LocalAccount | null> {
    const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
    const result: relationalStore.ResultSet = await store.querySql(
      'SELECT account_id, account_name, nickname, created_at, last_login_at, fail_count, lock_until FROM local_account WHERE account_id = ?',
      [accountId]
    );
    try {
      if (!result.goToFirstRow()) {
        return null;
      }
      return this.rowToAccount(result);
    } finally {
      result.close();
    }
  }

  private rowToAccount(rs: relationalStore.ResultSet): LocalAccount {
    const accountId: string = rs.getString(rs.getColumnIndex('account_id'));
    const accountName: string = rs.getString(rs.getColumnIndex('account_name'));
    const nickname: string = rs.getString(rs.getColumnIndex('nickname'));
    const createdAt: number = rs.getLong(rs.getColumnIndex('created_at'));
    const lastLoginAt: number = rs.getLong(rs.getColumnIndex('last_login_at'));
    const failCount: number = rs.getLong(rs.getColumnIndex('fail_count'));
    const lockUntil: number = rs.getLong(rs.getColumnIndex('lock_until'));
    const account: LocalAccount = {
      accountId: accountId,
      accountName: accountName,
      nickname: nickname,
      createdAt: createdAt,
      lastLoginAt: lastLoginAt,
      failCount: failCount,
      lockUntil: lockUntil
    };
    return account;
  }

  private async insertAccount(account: LocalAccount): Promise<void> {
    const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
    const bucket: relationalStore.ValuesBucket = {
      'account_id': account.accountId,
      'account_name': account.accountName,
      'nickname': account.nickname,
      'created_at': account.createdAt,
      'last_login_at': account.lastLoginAt,
      'fail_count': account.failCount,
      'lock_until': account.lockUntil
    };
    const rowId: number = await store.insert('local_account', bucket);
    if (rowId <= 0) {
      throw new Error('insert local_account returned invalid rowId');
    }
  }

  private async updateAccount(account: LocalAccount): Promise<void> {
    const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
    await store.executeSql(
      'UPDATE local_account SET account_name = ?, nickname = ?, last_login_at = ?, fail_count = ?, lock_until = ? WHERE account_id = ?',
      [account.accountName, account.nickname, account.lastLoginAt, account.failCount, account.lockUntil, account.accountId]
    );
  }
}
