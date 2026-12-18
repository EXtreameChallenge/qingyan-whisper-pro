import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { preferences, relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DatabaseHelper } from '../database/DatabaseHelper';
import { DataScope, OWNER_GUEST } from '../utils/DataScope';

const DOMAIN = 0x0009;
const TAG = 'AccountService';

/** Preferences 文件名 */
const PREF_NAME: string = 'account_store';
/** Preferences 中持久化的当前账号 ID 键 */
const PREF_KEY_CURRENT: string = 'current_account_id';
/** Preferences 中持久化的当前身份来源键：local / huawei_id */
const PREF_KEY_AUTH_SOURCE: string = 'auth_source';
/** 身份来源：本地离线账号 */
export const AUTH_SOURCE_LOCAL: string = 'local';
/** 身份来源：华为账号（Account Kit UnionID 映射） */
export const AUTH_SOURCE_HUAWEI: string = 'huawei_id';
/** 外部账号映射类型：华为账号 */
const EXTERNAL_TYPE_HUAWEI: string = 'huawei_id';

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
 * 外部账号映射（如华为账号 UnionID → 本地档案），
 * 只保存映射关系与脱敏标识，不替代 local_account。
 */
export interface ExternalAccountMapping {
  externalType: string;
  externalId: string;
  localAccountId: string;
  boundAt: number;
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
  private appContext: common.Context | null = null;
  private current: LocalAccount | null = null;
  /** 当前会话身份来源：AUTH_SOURCE_LOCAL / AUTH_SOURCE_HUAWEI */
  private authSource: string = '';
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
    this.appContext = context;
    const db: DatabaseHelper = DatabaseHelper.getInstance()!;
    await db.init(context);
    this.pref = await preferences.getPreferences(context, PREF_NAME);
    await DataScope.getInstance().init(context);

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
    // 华为账号（外部身份）与本地档案的映射表：external_id 存 UnionID，不落凭据
    const mappingSql: string = `
      CREATE TABLE IF NOT EXISTS external_account_mapping (
        external_type TEXT NOT NULL,
        external_id TEXT NOT NULL,
        local_account_id TEXT NOT NULL,
        bound_at INTEGER,
        PRIMARY KEY (external_type, external_id)
      )
    `;
    await store.executeSql(mappingSql);
    hilog.info(DOMAIN, TAG, 'AccountService initialized');
  }

  /** 当前会话的身份来源；未登录返回空串 */
  getAuthSource(): string {
    return this.authSource;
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
      const source: string = await this.pref.get(PREF_KEY_AUTH_SOURCE, AUTH_SOURCE_LOCAL) as string;
      this.authSource = source.length > 0 ? source : AUTH_SOURCE_LOCAL;
      AppStorage.setOrCreate('accountLoggedIn', true);
      AppStorage.setOrCreate('accountNickname', account.nickname);
      AppStorage.setOrCreate('accountAuthSource', this.authSource);
      // 2.3.0 收口：恢复会话后同步数据隔离 owner（首次登录账号会认领旧数据）
      if (this.appContext !== null) {
        await DataScope.getInstance().bindOwner(this.appContext, account.accountId);
      }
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
      this.authSource = AUTH_SOURCE_LOCAL;
      await this.pref!.put(PREF_KEY_CURRENT, accountId);
      await this.pref!.put(PREF_KEY_AUTH_SOURCE, AUTH_SOURCE_LOCAL);
      await this.pref!.flush();
      AppStorage.setOrCreate('accountLoggedIn', true);
      AppStorage.setOrCreate('accountNickname', nick);
      AppStorage.setOrCreate('accountAuthSource', AUTH_SOURCE_LOCAL);
      if (this.appContext !== null) {
        await DataScope.getInstance().bindOwner(this.appContext, accountId);
      }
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
      this.authSource = AUTH_SOURCE_LOCAL;
      await this.pref!.put(PREF_KEY_CURRENT, success.accountId);
      await this.pref!.put(PREF_KEY_AUTH_SOURCE, AUTH_SOURCE_LOCAL);
      await this.pref!.flush();
      AppStorage.setOrCreate('accountLoggedIn', true);
      AppStorage.setOrCreate('accountNickname', success.nickname);
      AppStorage.setOrCreate('accountAuthSource', AUTH_SOURCE_LOCAL);
      if (this.appContext !== null) {
        await DataScope.getInstance().bindOwner(this.appContext, success.accountId);
      }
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
      this.authSource = '';
      if (this.pref !== null) {
        await this.pref.delete(PREF_KEY_CURRENT);
        await this.pref.delete(PREF_KEY_AUTH_SOURCE);
        await this.pref.flush();
      }
      AppStorage.setOrCreate('accountLoggedIn', false);
      AppStorage.setOrCreate('accountNickname', '');
      AppStorage.setOrCreate('accountAuthSource', '');
      // 退出登录：数据范围切回访客（不删除账号数据，下次登录原样恢复）
      if (this.appContext !== null) {
        await DataScope.getInstance().bindOwner(this.appContext, OWNER_GUEST);
      }
      hilog.info(DOMAIN, TAG, 'logged out');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'logout failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
    }
  }

  /**
   * 华为账号登录（外部身份）→ 本地档案映射：
   *  - 已存在 external_account_mapping(external_type='huawei_id', external_id=UnionID) → 按映射恢复对应本地档案；
   *  - 首次登录 → 新建独立本地档案（hw_ 前缀账号名，无本地密码）+ 写入映射；
   *  - 不修改/不合并任何已有本地账号与 Asset 凭据（默认新建隔离，后续可加绑定）。
   * 网络错误、未同意等失败由调用方回退到本地账号表单。
   */
  async loginWithHuawei(unionID: string, nickName: string): Promise<AccountResult> {
    try {
      if (this.pref === null) {
        return this.fail('账号服务尚未初始化');
      }
      const externalId: string = unionID.trim();
      if (externalId.length === 0) {
        return this.fail('未获取到华为账号标识');
      }
      const now: number = Date.now();
      let mapped: ExternalAccountMapping | null =
        await this.queryMapping(EXTERNAL_TYPE_HUAWEI, externalId);
      let account: LocalAccount | null = null;
      if (mapped !== null) {
        account = await this.queryAccountById(mapped.localAccountId);
        if (account === null) {
          // 本地档案已被删除：清理陈旧映射后按首次登录重建
          await this.deleteMappingByExternal(EXTERNAL_TYPE_HUAWEI, externalId);
          mapped = null;
        }
      }
      if (account === null) {
        const accountId: string = this.generateAccountId();
        const accountName: string = await this.buildHuaweiAccountName(externalId);
        const nickname: string = this.normalizeHuaweiNickname(nickName, externalId);
        const created: LocalAccount = {
          accountId: accountId,
          accountName: accountName,
          nickname: nickname,
          createdAt: now,
          lastLoginAt: now,
          failCount: 0,
          lockUntil: 0
        };
        await this.insertAccount(created);
        const mapping: ExternalAccountMapping = {
          externalType: EXTERNAL_TYPE_HUAWEI,
          externalId: externalId,
          localAccountId: accountId,
          boundAt: now
        };
        await this.insertMapping(mapping);
        account = created;
      } else {
        const updated: LocalAccount = {
          accountId: account.accountId,
          accountName: account.accountName,
          nickname: account.nickname,
          createdAt: account.createdAt,
          lastLoginAt: now,
          failCount: 0,
          lockUntil: 0
        };
        await this.updateAccount(updated);
        account = updated;
      }
      this.current = account;
      this.authSource = AUTH_SOURCE_HUAWEI;
      await this.pref.put(PREF_KEY_CURRENT, account.accountId);
      await this.pref.put(PREF_KEY_AUTH_SOURCE, AUTH_SOURCE_HUAWEI);
      await this.pref.flush();
      AppStorage.setOrCreate('accountLoggedIn', true);
      AppStorage.setOrCreate('accountNickname', account.nickname);
      AppStorage.setOrCreate('accountAuthSource', AUTH_SOURCE_HUAWEI);
      if (this.appContext !== null) {
        await DataScope.getInstance().bindOwner(this.appContext, account.accountId);
      }
      hilog.info(DOMAIN, TAG, 'huawei login mapped: accountId=%{public}s, unionID=%{public}s',
        account.accountId, this.maskExternalId(externalId));
      return { ok: true, message: '华为账号登录成功', account: account };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'loginWithHuawei failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return this.fail('华为账号登录信息保存失败，请重试或改用本地账号');
    }
  }

  /**
   * 查询外部账号映射（脱敏：调用方仅按 UnionID 匹配）
   */
  async queryMapping(externalType: string, externalId: string): Promise<ExternalAccountMapping | null> {
    const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
    const result: relationalStore.ResultSet = await store.querySql(
      'SELECT external_type, external_id, local_account_id, bound_at FROM external_account_mapping WHERE external_type = ? AND external_id = ?',
      [externalType, externalId]
    );
    try {
      if (!result.goToFirstRow()) {
        return null;
      }
      return this.rowToMapping(result);
    } finally {
      result.close();
    }
  }

  /**
   * 注销当前账号（应用侧）：删除 external_account_mapping 映射、删除本地档案与 Asset 凭据、清除会话。
   * 华为账号登录的账号注销后，原 UnionID 再次登录会重新建独立档案（不恢复旧数据）。
   * 注意：应用侧注销不等于注销华为账号；华为账号侧授权可由页面调用 cancelAuthorization 撤销。
   */
  async cancelAccount(): Promise<AccountResult> {
    try {
      if (this.current === null) {
        return this.fail('当前未登录');
      }
      const accountId: string = this.current.accountId;
      const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
      await store.executeSql('DELETE FROM external_account_mapping WHERE local_account_id = ?', [accountId]);
      await this.removeSecret(accountId);
      await store.executeSql('DELETE FROM local_account WHERE account_id = ?', [accountId]);
      // 2.3.0 收口：注销时物理删除该账号名下业务数据（其他账号数据不受影响）
      await DataScope.getInstance().deleteAllForOwner(accountId);
      if (this.appContext !== null) {
        await DataScope.getInstance().bindOwner(this.appContext, OWNER_GUEST);
      }
      this.current = null;
      this.authSource = '';
      if (this.pref !== null) {
        await this.pref.delete(PREF_KEY_CURRENT);
        await this.pref.delete(PREF_KEY_AUTH_SOURCE);
        await this.pref.flush();
      }
      AppStorage.setOrCreate('accountLoggedIn', false);
      AppStorage.setOrCreate('accountNickname', '');
      AppStorage.setOrCreate('accountAuthSource', '');
      hilog.info(DOMAIN, TAG, 'account cancelled: accountId=%{public}s', accountId);
      return { ok: true, message: '账号已注销，本地档案与映射已删除', account: null };
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'cancelAccount failed: code=%{public}d msg=%{public}s',
        err.code, String(err.message));
      return this.fail('注销失败，请稍后重试');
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
      if (this.authSource === AUTH_SOURCE_HUAWEI) {
        return this.fail('华为账号登录的账号不支持本地密码，请使用华为账号登录或切换本地账号');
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
    this.authSource = '';
    AppStorage.setOrCreate('accountLoggedIn', false);
    AppStorage.setOrCreate('accountNickname', '');
    AppStorage.setOrCreate('accountAuthSource', '');
    // 2.3.0 收口：会话失效时数据 owner 同步退回访客
    if (this.appContext !== null) {
      DataScope.getInstance().bindOwner(this.appContext, OWNER_GUEST).catch((error: Error): void => {
        hilog.warn(DOMAIN, TAG, 'clearSession bindOwner failed: %{public}s', error.message);
      });
    }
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

  private async insertMapping(mapping: ExternalAccountMapping): Promise<void> {
    const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
    const bucket: relationalStore.ValuesBucket = {
      'external_type': mapping.externalType,
      'external_id': mapping.externalId,
      'local_account_id': mapping.localAccountId,
      'bound_at': mapping.boundAt
    };
    const rowId: number = await store.insert('external_account_mapping', bucket);
    if (rowId <= 0) {
      throw new Error('insert external_account_mapping returned invalid rowId');
    }
  }

  private async deleteMappingByExternal(externalType: string, externalId: string): Promise<void> {
    const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
    await store.executeSql(
      'DELETE FROM external_account_mapping WHERE external_type = ? AND external_id = ?',
      [externalType, externalId]
    );
  }

  private rowToMapping(rs: relationalStore.ResultSet): ExternalAccountMapping {
    const mapping: ExternalAccountMapping = {
      externalType: rs.getString(rs.getColumnIndex('external_type')),
      externalId: rs.getString(rs.getColumnIndex('external_id')),
      localAccountId: rs.getString(rs.getColumnIndex('local_account_id')),
      boundAt: rs.getLong(rs.getColumnIndex('bound_at'))
    };
    return mapping;
  }

  /** 华为账号档案的本地账号名：hw_ + UnionID 的 SHA256 前 12 位十六进制（稳定、不暴露原值、满足本地账号名规则） */
  private async buildHuaweiAccountName(unionID: string): Promise<string> {
    try {
      const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
      const data: cryptoFramework.DataBlob = { data: this.encode('hw_' + unionID) };
      await md.update(data);
      const digest: cryptoFramework.DataBlob = await md.digest();
      const bytes: Uint8Array = digest.data;
      let hex: string = '';
      for (let i = 0; i < 6 && i < bytes.length; i++) {
        const part: string = bytes[i].toString(16);
        hex = hex + (part.length === 1 ? '0' + part : part);
      }
      return 'hw_' + hex;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'hash unionID failed: code=%{public}d', err.code);
      return 'hw_' + this.generateAccountId().substring(0, 12);
    }
  }

  /** 华为账号昵称规范化：空则用「华为用户」，超长截断到 16 字符 */
  private normalizeHuaweiNickname(nickName: string, unionID: string): string {
    let nick: string = nickName.trim();
    if (nick.length === 0) {
      const tail: string = unionID.length > 4 ? unionID.substring(unionID.length - 4) : unionID;
      nick = '华为用户' + tail;
    }
    if (nick.length > 16) {
      nick = nick.substring(0, 16);
    }
    return nick;
  }

  /** UnionID 脱敏：前 4 + **** + 后 4 */
  private maskExternalId(id: string): string {
    if (id.length <= 8) {
      return '****';
    }
    return id.substring(0, 4) + '****' + id.substring(id.length - 4);
  }
}
