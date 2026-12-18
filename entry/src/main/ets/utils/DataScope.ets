import { preferences, relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DatabaseHelper, formatDbError } from '../database/DatabaseHelper';

const DOMAIN = 0x0001;
const TAG = 'DataScope';
const PREF_NAME: string = 'data_scope_store';
const KEY_OWNER: string = 'owner_account_id';
const KEY_LEGACY_CLAIMED: string = 'legacy_claimed';

/** 未登录访客的数据所有者键 */
export const OWNER_GUEST: string = 'guest';

/**
 * 2.3.0 收口（R2 账号数据隔离）：当前数据所有者（owner_account_id）统一入口。
 *
 * 设计：
 * - 同一 SQLite 库内按 `owner_account_id` 行级隔离：notification_item / intelligence_item / chat_message
 *   三张业务表各带 owner_account_id 列（DB v11 起，ADD COLUMN 幂等迁移）；
 * - 登录账号（本地账号 accountId 或华为账号映射档案的 accountId）→ owner = accountId；
 *   未登录 / 退出登录 → owner = 'guest'；
 * - 旧数据（owner_account_id = ''）在首次有账号登录时一次性认领给该账号（legacy_claimed 标记），
 *   此后其他账号与访客都看不到这批数据；未登录时产生的数据 owner = 'guest'；
 * - owner 持久化在 Preferences（data_scope_store），ExtensionAbility / FormAbility 等独立进程
 *   init 后可恢复同一 owner，保证服务卡片 / 通知监听与主界面看到同一份数据；
 * - AccountService 是唯一切换入口（register/login/loginWithHuawei/reloginFromStore/logout/cancelAccount）。
 */
export class DataScope {
  private static instance: DataScope | null = null;

  private ownerId: string = OWNER_GUEST;
  private pref: preferences.Preferences | null = null;
  private context: common.Context | null = null;

  private constructor() {
  }

  static getInstance(): DataScope {
    if (DataScope.instance === null) {
      DataScope.instance = new DataScope();
    }
    return DataScope.instance;
  }

  /** 当前数据所有者（未初始化时为 guest） */
  getOwnerId(): string {
    return this.ownerId;
  }

  /** DAO 层使用：确保已尝试从持久化恢复 owner（同步返回，首次可能仍是 guest，init 后即一致） */
  async init(context: common.Context): Promise<void> {
    this.context = context;
    if (this.pref !== null) {
      return;
    }
    try {
      this.pref = await preferences.getPreferences(context, PREF_NAME);
      const saved: string = await this.pref.get(KEY_OWNER, OWNER_GUEST) as string;
      this.ownerId = saved.length > 0 ? saved : OWNER_GUEST;
      hilog.info(DOMAIN, TAG, 'DataScope initialized, owner=%{public}s', this.ownerId);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'DataScope init failed: %{public}s', formatDbError(error));
    }
  }

  /**
   * 绑定数据所有者（登录 / 会话恢复 / 退出 / 注销时由 AccountService 调用）。
   * 首次有账号登录时做旧数据一次性认领。
   */
  async bindOwner(context: common.Context, ownerId: string): Promise<void> {
    try {
      await this.init(context);
      const normalized: string = ownerId !== undefined && ownerId.length > 0 ? ownerId : OWNER_GUEST;
      this.ownerId = normalized;
      if (this.pref !== null) {
        await this.pref.put(KEY_OWNER, normalized);
        await this.pref.flush();
      }
      hilog.info(DOMAIN, TAG, 'owner bound: %{public}s', normalized);
      if (normalized === OWNER_GUEST || this.pref === null) {
        return;
      }
      const claimed: boolean = await this.pref.get(KEY_LEGACY_CLAIMED, false) as boolean;
      if (claimed) {
        return;
      }
      const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
      await store.executeSql(
        "UPDATE intelligence_item SET owner_account_id = ? WHERE owner_account_id IS NULL OR owner_account_id = ''",
        [normalized]);
      await store.executeSql(
        "UPDATE notification_item SET owner_account_id = ? WHERE owner_account_id IS NULL OR owner_account_id = ''",
        [normalized]);
      await store.executeSql(
        "UPDATE chat_message SET owner_account_id = ? WHERE owner_account_id IS NULL OR owner_account_id = ''",
        [normalized]);
      await this.pref.put(KEY_LEGACY_CLAIMED, true);
      await this.pref.flush();
      hilog.info(DOMAIN, TAG, 'legacy data claimed by owner=%{public}s', normalized);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'bindOwner failed: %{public}s', formatDbError(error));
    }
  }

  /** 注销账号：物理删除该 owner 名下的全部业务数据（不触碰其他账号） */
  async deleteAllForOwner(ownerId: string): Promise<void> {
    if (ownerId === undefined || ownerId.length === 0 || ownerId === OWNER_GUEST) {
      return;
    }
    try {
      const store: relationalStore.RdbStore = DatabaseHelper.getInstance()!.getStore();
      await store.executeSql('DELETE FROM intelligence_item WHERE owner_account_id = ?', [ownerId]);
      await store.executeSql('DELETE FROM chat_message WHERE owner_account_id = ?', [ownerId]);
      await store.executeSql('DELETE FROM notification_item WHERE owner_account_id = ?', [ownerId]);
      hilog.info(DOMAIN, TAG, 'owner data deleted: %{public}s', ownerId);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'deleteAllForOwner failed: %{public}s', formatDbError(error));
    }
  }
}