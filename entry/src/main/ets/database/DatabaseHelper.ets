import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0001;
const TAG = 'DatabaseHelper';
const DB_NAME = 'notification_intelligence.db';
// R39：8 → 9，新增 intelligence_item.is_demo（演示数据标记列）
// R3-§5.3：9 → 10，新增 intelligence_item.entities（实体 JSON 列，DEFAULT '{}'）
// 2.3.0 收口（R2 数据隔离）：10 → 11，三张业务表新增 owner_account_id（行级账号隔离，DEFAULT '' = 旧数据待认领）
// 2.3.5 架构 B：11 → 12，intelligence_item 新增 has_action（分类标签与可执行任务解耦）
const DB_VERSION = 12;

/**
 * 期望的表结构（不含自增主键 id）。ENG-005：迁移改为按 PRAGMA table_info 的
 * 实际结果逐列检查，不再把 user_version 当作「是否需要补列」的判据。
 * definition 与 createTables() 的类型一致；NOT NULL 列附带与模型初始值相同的
 * DEFAULT，以兼容 SQLite 对 ADD COLUMN ... NOT NULL 的限制。
 */
interface ColumnSpec {
  table: string;
  column: string;
  definition: string;
}

const REQUIRED_COLUMNS: ColumnSpec[] = [
  { table: 'notification_item', column: 'notification_id', definition: 'TEXT' },
  { table: 'notification_item', column: 'app_name', definition: "TEXT NOT NULL DEFAULT ''" },
  { table: 'notification_item', column: 'app_bundle', definition: "TEXT NOT NULL DEFAULT ''" },
  { table: 'notification_item', column: 'sender', definition: "TEXT DEFAULT ''" },
  { table: 'notification_item', column: 'group_name', definition: "TEXT DEFAULT ''" },
  { table: 'notification_item', column: 'title', definition: 'TEXT' },
  { table: 'notification_item', column: 'content', definition: "TEXT NOT NULL DEFAULT ''" },
  { table: 'notification_item', column: 'timestamp', definition: 'INTEGER NOT NULL DEFAULT 0' },
  { table: 'notification_item', column: 'raw_text', definition: "TEXT DEFAULT ''" },
  { table: 'notification_item', column: 'is_processed', definition: 'INTEGER DEFAULT 0' },
  { table: 'notification_item', column: 'source_type', definition: "TEXT DEFAULT ''" },
  // 2.3.0 收口：数据所有者（guest / accountId）；老库 ADD COLUMN DEFAULT ''，首次账号登录时由 DataScope 认领
  { table: 'notification_item', column: 'owner_account_id', definition: "TEXT NOT NULL DEFAULT ''" },
  { table: 'intelligence_item', column: 'notification_id', definition: 'INTEGER NOT NULL DEFAULT 0' },
  { table: 'intelligence_item', column: 'category', definition: "TEXT NOT NULL DEFAULT 'OTHER'" },
  { table: 'intelligence_item', column: 'summary', definition: "TEXT DEFAULT ''" },
  { table: 'intelligence_item', column: 'action_item', definition: "TEXT DEFAULT ''" },
  // 2.3.5：是否可执行任务（1 = 进入待办/提醒/助理检索；0 = 纯情报）。老库 ALTER 默认 0，迁移后回填旧 TODO。
  { table: 'intelligence_item', column: 'has_action', definition: 'INTEGER NOT NULL DEFAULT 0' },
  { table: 'intelligence_item', column: 'due_time', definition: "TEXT DEFAULT ''" },
  // R24：地点字段。老库由 upgradeIfNeeded 逐列 ALTER 补齐，新库直接建列。
  { table: 'intelligence_item', column: 'location', definition: "TEXT DEFAULT ''" },
  // R25：人物字段。与 location 同一迁移机制（逐列 ALTER，幂等）。
  { table: 'intelligence_item', column: 'person', definition: "TEXT DEFAULT ''" },
  { table: 'intelligence_item', column: 'confidence', definition: 'REAL DEFAULT 0' },
  { table: 'intelligence_item', column: 'process_source', definition: "TEXT NOT NULL DEFAULT 'legacy'" },
  { table: 'intelligence_item', column: 'timestamp', definition: 'INTEGER NOT NULL DEFAULT 0' },
  { table: 'intelligence_item', column: 'is_read', definition: 'INTEGER DEFAULT 0' },
  { table: 'intelligence_item', column: 'is_completed', definition: 'INTEGER DEFAULT 0' },
  { table: 'intelligence_item', column: 'app_name', definition: "TEXT DEFAULT ''" },
  { table: 'intelligence_item', column: 'sender', definition: "TEXT DEFAULT ''" },
  { table: 'intelligence_item', column: 'group_name', definition: "TEXT DEFAULT ''" },
  { table: 'intelligence_item', column: 'priority', definition: 'INTEGER DEFAULT 0' },
  // R39：演示数据标记。1 = 演示数据标记位，可一键清除；
  // 真实链路写入一律为 0（DAO 不写该列，走列默认值），因此清除演示数据永远不会
  // 误删用户真实情报。老库由 upgradeIfNeeded 逐列 ALTER 补齐（幂等）。
  { table: 'intelligence_item', column: 'is_demo', definition: 'INTEGER DEFAULT 0' },
  // R3 §5.3：实体 JSON 列。规则 + 端侧 NLP 合并去重后序列化；老库逐列 ALTER 补齐（幂等）。
  { table: 'intelligence_item', column: 'entities', definition: "TEXT DEFAULT '{}'" },
  { table: 'intelligence_item', column: 'owner_account_id', definition: "TEXT NOT NULL DEFAULT ''" },
  // R24：AI 助理聊天记录。会话维度用 session_id，当前单会话固定 'default'，
  // 字段先留好，将来做多会话不必再迁移。
  { table: 'chat_message', column: 'session_id', definition: "TEXT NOT NULL DEFAULT 'default'" },
  { table: 'chat_message', column: 'role', definition: "TEXT NOT NULL DEFAULT 'user'" },
  { table: 'chat_message', column: 'content', definition: "TEXT NOT NULL DEFAULT ''" },
  { table: 'chat_message', column: 'timestamp', definition: 'INTEGER NOT NULL DEFAULT 0' },
  { table: 'chat_message', column: 'owner_account_id', definition: "TEXT NOT NULL DEFAULT ''" }
];

/**
 * 把数据库异常转成可读文本。
 * ENG-004 中 JSON.stringify(new Error(String(error))) 只会得到 {}，
 * 真实错误码（如 14800021 / no such column）在跨层抛出时全部丢失；
 * 这里优先保留原始异常的可序列化内容与字符串描述，不使用类型断言，避免 ArkTS 编译风险。
 */
export function formatDbError(error: Object): string {
  const raw: string = JSON.stringify(error);
  const text: string = String(error);
  if (raw.length === 0 || raw === 'null' || raw === '{}') {
    return text.length > 0 ? text : 'unknown database error';
  }
  if (text.length === 0 || text === '[object Object]' || text === raw) {
    return raw;
  }
  return `${raw} | ${text}`;
}

export class DatabaseHelper {
  private static instance: DatabaseHelper | null = null;
  private store: relationalStore.RdbStore | null = null;
  private initPromise: Promise<void> | null = null;

  private constructor() {}

  static getInstance(): DatabaseHelper | null {
    if (!DatabaseHelper.instance) {
      DatabaseHelper.instance = new DatabaseHelper();
    }
    return DatabaseHelper.instance;
  }

  /**
   * 接受 common.Context：UIAbility 与 ExtensionAbility 都可初始化数据库。
   * 用 initPromise 保证并发调用只执行一次，避免通知回调与应用启动互相踩踏。
   */
  async init(context: common.Context): Promise<void> {
    if (this.initPromise) {
      return this.initPromise;
    }
    this.initPromise = this.doInit(context);
    return this.initPromise;
  }

  private async doInit(context: common.Context): Promise<void> {
    const config: relationalStore.StoreConfig = {
      name: DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    };

    this.store = await relationalStore.getRdbStore(context, config);
    await this.createTables();
    await this.upgradeIfNeeded();
    await this.ensureIndexes();
    hilog.info(DOMAIN, TAG, 'Database initialized, version: %d', DB_VERSION);
  }

  /**
   * 性能索引：DAO 大量按 timestamp / category / is_completed / session_id 过滤排序，
   * 原表均无索引，数据增长后会退化为全表扫描。
   * 放在 upgradeIfNeeded 之后执行，保证引用的列已存在（老库由 ALTER 补齐）。
   * CREATE INDEX IF NOT EXISTS 幂等，每次初始化执行成本可忽略；失败不影响主流程。
   */
  private async ensureIndexes(): Promise<void> {
    const store = this.store;
    if (!store) {
      return;
    }
    const indexSqls: string[] = [
      'CREATE INDEX IF NOT EXISTS idx_notif_notification_id ON notification_item(notification_id)',
      'CREATE INDEX IF NOT EXISTS idx_notif_processed_ts ON notification_item(is_processed, timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_intel_timestamp ON intelligence_item(timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_intel_category_ts ON intelligence_item(category, timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_intel_completed ON intelligence_item(is_completed, timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_chat_session_ts ON chat_message(session_id, timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_intel_owner_ts ON intelligence_item(owner_account_id, timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_intel_owner_action ON intelligence_item(owner_account_id, has_action, is_completed)',
      'CREATE INDEX IF NOT EXISTS idx_notif_owner_ts ON notification_item(owner_account_id, timestamp)',
      'CREATE INDEX IF NOT EXISTS idx_chat_owner_session ON chat_message(owner_account_id, session_id)'
    ];
    for (const sql of indexSqls) {
      try {
        await store.executeSql(sql);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'Create index failed (non-fatal): %{public}s', formatDbError(error));
      }
    }
  }

  private async createTables(): Promise<void> {
    if (!this.store) {
      throw new Error('Database not initialized');
    }

    const notificationTableSql = `
      CREATE TABLE IF NOT EXISTS notification_item (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        notification_id TEXT,
        app_name TEXT NOT NULL,
        app_bundle TEXT NOT NULL,
        sender TEXT,
        group_name TEXT,
        title TEXT,
        content TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        raw_text TEXT,
        is_processed INTEGER DEFAULT 0,
        source_type TEXT DEFAULT '',
        owner_account_id TEXT NOT NULL DEFAULT ''
      )
    `;

    const intelligenceTableSql = `
      CREATE TABLE IF NOT EXISTS intelligence_item (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        notification_id INTEGER NOT NULL,
        category TEXT NOT NULL,
        summary TEXT,
        action_item TEXT,
        has_action INTEGER NOT NULL DEFAULT 0,
        due_time TEXT,
        location TEXT DEFAULT '',
        person TEXT DEFAULT '',
        confidence REAL,
        process_source TEXT NOT NULL DEFAULT 'legacy',
        timestamp INTEGER NOT NULL,
        is_read INTEGER DEFAULT 0,
        is_completed INTEGER DEFAULT 0,
        app_name TEXT,
        sender TEXT,
        group_name TEXT,
        priority INTEGER DEFAULT 0,
        is_demo INTEGER DEFAULT 0,
        entities TEXT DEFAULT '{}',
        owner_account_id TEXT NOT NULL DEFAULT '',
        FOREIGN KEY (notification_id) REFERENCES notification_item(id)
      )
    `;

    // R24：AI 助理聊天记录表。用 RDB 而非 Preferences——
    // 聊天记录会随时间线性增长，Preferences 全量读写的模型不适合。
    const chatTableSql = `
      CREATE TABLE IF NOT EXISTS chat_message (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL DEFAULT 'default',
        role TEXT NOT NULL,
        content TEXT NOT NULL DEFAULT '',
        timestamp INTEGER NOT NULL DEFAULT 0,
        owner_account_id TEXT NOT NULL DEFAULT ''
      )
    `;

    await this.store.executeSql(notificationTableSql);
    await this.store.executeSql(intelligenceTableSql);
    await this.store.executeSql(chatTableSql);
    hilog.info(DOMAIN, TAG, 'Tables created');
  }

  /**
   * ENG-005 结构迁移：按实际列检查，而不是只看 user_version。
   *
   * 旧版缺陷：旧库 user_version 已是 2，但 notification_item 缺
   * notification_id / title / source_type 三列；原实现仅在
   * currentVersion < DB_VERSION 时才补列，于是整段迁移被跳过，
   * DAO 写入时触发 SQLite 14800021 (no such column)。
   *
   * 现在的规则：
   * 1) 每次初始化都用 PRAGMA table_info 逐列核对 REQUIRED_COLUMNS；
   * 2) 只 ALTER 真正缺失的列，已存在则跳过 —— 重复执行不会重复加列；
   * 3) 并发：同一进程由 initPromise 串行化；SQLite 对同一 DB 的
   *    DDL 由文件锁串行化，若另一路径刚好补上同一列，本进程会收到
   *    duplicate column，此处复查列存在性后按成功处理；
   * 4) 全部列复核通过后才写 user_version，迁移失败绝不推进版本号；
   * 5) 只做 CREATE IF NOT EXISTS / ALTER ADD COLUMN / PRAGMA，
   *    不 DROP、不重建表、不删除任何记录。
   */
  private async upgradeIfNeeded(): Promise<void> {
    const store = this.store;
    if (!store) {
      throw new Error('Database not initialized');
    }

    try {
      const currentVersion = await this.getUserVersion();
      hilog.info(DOMAIN, TAG, 'Schema check: user_version=%d, target=%d', currentVersion, DB_VERSION);

      let added = 0;
      for (const spec of REQUIRED_COLUMNS) {
        if (await this.hasColumn(spec.table, spec.column)) {
          continue;
        }
        const sql = `ALTER TABLE ${spec.table} ADD COLUMN ${spec.column} ${spec.definition}`;
        try {
          await store.executeSql(sql);
          added = added + 1;
          hilog.info(DOMAIN, TAG, 'Added column %{public}s.%{public}s', spec.table, spec.column);
        } catch (alterError) {
          // 跨进程并发：另一进程可能刚刚补上该列，按实际结构复查后容错
          if (await this.hasColumn(spec.table, spec.column)) {
            hilog.warn(DOMAIN, TAG, 'Column %{public}s.%{public}s already added by another process',
              spec.table, spec.column);
          } else {
            throw new Error(`Add column ${spec.table}.${spec.column} failed: ${formatDbError(alterError)}`);
          }
        }
      }

      // 回填历史数据：老库新增 has_action 后默认 0，旧 TODO 行必须补成 1，否则升级后待办列表清空
      await store.executeSql('UPDATE intelligence_item SET has_action = 1 WHERE category = \'TODO\' AND has_action = 0');

      // 复核所有列确实存在，才允许推进版本号
      const missing = await this.findMissingColumns();
      if (missing.length > 0) {
        throw new Error(`Schema incomplete, missing columns: ${missing.join(', ')}`);
      }

      if (currentVersion < DB_VERSION) {
        await store.executeSql(`PRAGMA user_version = ${DB_VERSION}`);
        hilog.info(DOMAIN, TAG, 'user_version updated: %d -> %d', currentVersion, DB_VERSION);
      }
      hilog.info(DOMAIN, TAG, 'Schema ready at v%d, columns added this run: %d', DB_VERSION, added);
    } catch (error) {
      const detail = formatDbError(error);
      hilog.error(DOMAIN, TAG, 'Database upgrade failed: %{public}s', detail);
      throw new Error(`Database upgrade failed: ${detail}`);
    }
  }

  private async getUserVersion(): Promise<number> {
    const cursor = await this.store!.querySql('PRAGMA user_version');
    let version = 0;
    if (cursor.goToFirstRow()) {
      version = cursor.getLong(0);
    }
    cursor.close();
    return version;
  }

  private async findMissingColumns(): Promise<string[]> {
    const missing: string[] = [];
    for (const spec of REQUIRED_COLUMNS) {
      if (!(await this.hasColumn(spec.table, spec.column))) {
        missing.push(`${spec.table}.${spec.column}`);
      }
    }
    return missing;
  }

  private async hasColumn(table: string, column: string): Promise<boolean> {
    const result = await this.store!.querySql(`PRAGMA table_info(${table})`);
    let found = false;
    while (result.goToNextRow()) {
      if (result.getString(result.getColumnIndex('name')) === column) {
        found = true;
        break;
      }
    }
    result.close();
    return found;
  }

  getStore(): relationalStore.RdbStore {
    if (!this.store) {
      throw new Error('Database not initialized');
    }
    return this.store;
  }
}
