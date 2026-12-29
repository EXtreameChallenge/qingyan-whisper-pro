#!/usr/bin/env node
/**
 * 全链路端到端自测（无设备）：消息 → MessageSplitter 发送人解析 → NotificationListenerService 入库去重
 * → AIExtractService（规则分类 + 独立可执行判定 + 时间/地点/标题/摘要）→ 真实 SQLite 上的生产 DAO
 * → 待办查询 / 统计 / 自动提醒 → ReminderService 幂等与取消 → DB v11→v12 迁移回填。
 *
 * 用法：node scripts/selftest/run-pipeline-e2e-test.mjs
 * 说明：临时目录里的 .mts 由生产 .ets 原样拷贝并仅改写 import 路径；@kit.* 用内存桩替代。
 */
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(fileURLToPath(new URL('../..', import.meta.url)));
const SRC = join(ROOT, 'entry', 'src', 'main', 'ets');
const tmp = mkdtempSync(join(tmpdir(), 'wp-pipeline-e2e-'));

function writeModule(relPath, transform) {
  let code = readFileSync(join(SRC, relPath), 'utf8');
  if (transform) {
    code = transform(code);
  }
  writeFileSync(join(tmp, relPath.split('/').pop().replace(/\.ets$/, '.mts')), code);
}

function stripDecorators(code) {
  return code
    .replace(/^\s*@ObservedV2\s*$/gm, '')
    .replace(/^(\s*)@Trace\s+/gm, '$1');
}

function commonRewrites(code) {
  return code
    .replaceAll("'@kit.PerformanceAnalysisKit'", "'./sdk-stubs.mts'")
    .replaceAll("'@kit.ArkData'", "'./sdk-stubs.mts'")
    .replaceAll("'@kit.AbilityKit'", "'./sdk-stubs.mts'")
    .replaceAll("'@kit.BackgroundTasksKit'", "'./sdk-stubs.mts'")
    .replaceAll("'@kit.NotificationKit'", "'./sdk-stubs.mts'")
    .replaceAll("'@kit.BasicServicesKit'", "'./sdk-stubs.mts'")
    .replaceAll("'../models/IntelligenceItem'", "'./IntelligenceItem.mts'")
    .replaceAll("'../models/NotificationItem'", "'./NotificationItem.mts'")
    .replaceAll("'./DatabaseHelper'", "'./DatabaseHelper.mts'")
    .replaceAll("'./IntelligenceDao'", "'./IntelligenceDao.mts'")
    .replaceAll("'./NotificationDao'", "'./NotificationDao.mts'")
    .replaceAll("'../database/IntelligenceDao'", "'./IntelligenceDao.mts'")
    .replaceAll("'../database/NotificationDao'", "'./NotificationDao.mts'")
    .replaceAll("'../database/DatabaseHelper'", "'./DatabaseHelper.mts'")
    .replaceAll("'../utils/DataScope'", "'./DataScope.mts'")
    .replaceAll("'../ai/AIExtractService'", "'./AIExtractService.mts'")
    .replaceAll("'./DataRefreshBus'", "'./DataRefreshBus.mts'")
    .replaceAll("'./ReminderService'", "'./ReminderService.mts'")
    .replaceAll("'../utils/MessageSplitter'", "'./MessageSplitter.mts'")
    .replaceAll("'./MessageSplitter'", "'./MessageSplitter.mts'")
    .replaceAll("'../services/ApiClientService'", "'./ApiClientService.mts'")
    .replaceAll("'../utils/SettingsService'", "'./SettingsService.mts'")
    .replaceAll("'../services/OnDeviceNlpService'", "'./OnDeviceNlpService.mts'")
    .replaceAll("'./RuleClassifier'", "'./RuleClassifier.mts'")
    .replaceAll("'./SmartRefiner'", "'./SmartRefiner.mts'")
    .replaceAll("'./EntityExtractor'", "'./EntityExtractor.mts'");
}

try {
  writeModule('models/IntelligenceItem.ets', (c) => commonRewrites(stripDecorators(c)));
  writeModule('models/NotificationItem.ets', (c) => commonRewrites(stripDecorators(c)));
  writeModule('ai/RuleClassifier.ets', commonRewrites);
  writeModule('ai/EntityExtractor.ets', commonRewrites);
  writeModule('ai/SmartRefiner.ets', (c) =>
    commonRewrites(c).replace(
      "import { EntityItem } from './EntityExtractor.mts';",
      "import type { EntityItem } from './EntityExtractor.mts';"
    )
  );
  writeModule('utils/MessageSplitter.ets', commonRewrites);
  writeModule('database/DatabaseHelper.ets', commonRewrites);
  writeModule('database/IntelligenceDao.ets', commonRewrites);
  writeModule('database/NotificationDao.ets', commonRewrites);
  writeModule('services/ReminderService.ets', commonRewrites);
  writeModule('ai/AIExtractService.ets', (c) =>
    commonRewrites(c)
      .replace(
        "import { extractEntities, entitiesToJson, entityTypeLabel, EntityItem } from './EntityExtractor.mts';",
        "import { extractEntities, entitiesToJson, entityTypeLabel } from './EntityExtractor.mts';\nimport type { EntityItem } from './EntityExtractor.mts';"
      )
  );
  writeModule('services/NotificationListenerService.ets', (c) =>
    commonRewrites(c).replace(
      "import { ReminderService, TodoRemindInput } from './ReminderService.mts';",
      "import { ReminderService } from './ReminderService.mts';\nimport type { TodoRemindInput } from './ReminderService.mts';"
    )
  );

  // sdk-stubs：内存 SQLite（node:sqlite）+ 系统 API 桩
  writeFileSync(join(tmp, 'sdk-stubs.mts'), `
import { DatabaseSync } from 'node:sqlite';

export const hilog = { info(): void {}, warn(): void {}, error(): void {}, debug(): void {} };
export const common: any = {};
export class BusinessError extends Error { code: number = 0; }
export const notificationManager: any = {
  SlotType: { SERVICE_INFORMATION: 0 },
  async isNotificationEnabled(): Promise<boolean> { return true; },
  async requestEnableNotification(_ctx: any): Promise<void> {}
};
export const reminderAgentManager: any = {
  ReminderType: { REMINDER_TYPE_CALENDAR: 0 },
  ActionButtonType: { ACTION_BUTTON_TYPE_CLOSE: 0, ACTION_BUTTON_TYPE_SNOOZE: 1 },
  active: new Map<number, any>(),
  published: [] as Array<{ id: number; req: any }>,
  cancelled: [] as number[],
  nextId: 1001,
  async publishReminder(req: any): Promise<number> {
    const id = this.nextId++;
    this.published.push({ id, req });
    this.active.set(id, req);
    return id;
  },
  async cancelReminder(id: number): Promise<void> {
    this.cancelled.push(id);
    this.active.delete(id);
  }
};
const prefMap = new Map<string, any>();
export const preferences: any = {
  async getPreferences(_ctx: any, _name: string): Promise<any> {
    return {
      async get(key: string, def: any): Promise<any> { return prefMap.has(key) ? prefMap.get(key) : def; },
      async put(key: string, val: any): Promise<void> { prefMap.set(key, val); },
      async delete(key: string): Promise<void> { prefMap.delete(key); },
      async flush(): Promise<void> {}
    };
  }
};
class Predicates {
  table: string;
  conds: Array<[string, any]> = [];
  constructor(table: string) { this.table = table; }
  equalTo(col: string, val: any): Predicates { this.conds.push([col, val]); return this; }
  and(): Predicates { return this; }
}
class Cursor {
  rows: any[];
  idx: number = -1;
  keys: string[];
  constructor(rows: any[]) { this.rows = rows; this.keys = rows.length > 0 ? Object.keys(rows[0]) : []; }
  private value(col: string | number): any {
    const row = this.rows[this.idx];
    if (typeof col === 'number') {
      if (col < 0 || col >= this.keys.length) return undefined;
      return row[this.keys[col]];
    }
    return row[col];
  }
  goToFirstRow(): boolean { this.idx = this.rows.length > 0 ? 0 : -1; return this.rows.length > 0; }
  goToNextRow(): boolean { this.idx++; return this.idx < this.rows.length; }
  getColumnIndex(name: string): number { return this.keys.indexOf(name); }
  getLong(col: string | number): number { return Number(this.value(col)); }
  getString(col: string | number): string {
    const v = this.value(col);
    return v === null || v === undefined ? '' : String(v);
  }
  getDouble(col: string | number): number { return Number(this.value(col)); }
  close(): void {}
}
export class MemoryRdbStore {
  db: DatabaseSync;
  constructor() { this.db = new DatabaseSync(':memory:'); }
  async executeSql(sql: string, args: any[] = []): Promise<void> {
    this.db.prepare(sql).run(...args);
  }
  async querySql(sql: string, args: any[] = []): Promise<Cursor> {
    const rows = this.db.prepare(sql).all(...args);
    return new Cursor(rows);
  }
  async insert(table: string, bucket: Record<string, any>): Promise<number> {
    const cols = Object.keys(bucket);
    const sql = 'INSERT INTO ' + table + ' (' + cols.join(',') + ') VALUES (' + cols.map(() => '?').join(',') + ')';
    const res = this.db.prepare(sql).run(...cols.map((c) => bucket[c]));
    return Number(res.lastInsertRowid);
  }
  async update(bucket: Record<string, any>, pred: Predicates): Promise<number> {
    const cols = Object.keys(bucket);
    const sets = cols.map((c) => c + ' = ?').join(', ');
    const where = pred.conds.map(([c]) => c + ' = ?').join(' AND ');
    const args = cols.map((c) => bucket[c]).concat(pred.conds.map(([, v]) => v));
    const res = this.db.prepare('UPDATE ' + pred.table + ' SET ' + sets + ' WHERE ' + where).run(...args);
    return Number(res.changes);
  }
  raw(sql: string, args: any[] = []): any[] { return this.db.prepare(sql).all(...args); }
  exec(sql: string): void { this.db.exec(sql); }
}
export const relationalStore: any = {
  SecurityLevel: { S1: 'S1' },
  RdbPredicates: Predicates,
  async getRdbStore(_ctx: any, _cfg: any): Promise<any> { return (globalThis as any).__rdbStore; }
};
`);

  // 最小业务桩：只替换数据库助手之外的 UI/设置依赖，业务 DAO 与服务均为生产实现
  writeFileSync(join(tmp, 'DataScope.mts'), `
export class DataScope {
  private static inst: DataScope = new DataScope();
  static getInstance(): DataScope { return DataScope.inst; }
  async init(_ctx: any): Promise<void> {}
  getOwnerId(): string { return (globalThis as any).__ownerId || 'accA'; }
}
`);
  writeFileSync(join(tmp, 'DataRefreshBus.mts'), `export function notifyDataChanged(): void {}\n`);
  writeFileSync(join(tmp, 'ApiClientService.mts'), `
export class MessageAnalysis {}
export class ApiClientService {
  async analyzeMessages(_messages: any[]): Promise<MessageAnalysis[]> { throw new Error('API disabled in selftest'); }
}
`);
  writeFileSync(join(tmp, 'SettingsService.mts'), `
export class SettingsService {
  private static inst: SettingsService = new SettingsService();
  static getInstance(): SettingsService { return SettingsService.inst; }
  async getApiConfig(): Promise<any> { return { enabled: false, apiKey: '', model: '' }; }
  async getWhitelistKeywords(): Promise<string[]> { return []; }
  async getBlacklistKeywords(): Promise<string[]> { return []; }
}
`);
  writeFileSync(join(tmp, 'OnDeviceNlpService.mts'), `
export class NlpAnalysis {}
export class OnDeviceNlpService {
  private static inst: OnDeviceNlpService = new OnDeviceNlpService();
  static getInstance(): OnDeviceNlpService { return OnDeviceNlpService.inst; }
  async analyze(_text: string): Promise<any> { return { available: false, entities: [] }; }
}
`);

  writeFileSync(join(tmp, 'test.mts'), `
import { DatabaseHelper } from './DatabaseHelper.mts';
import { IntelligenceDao } from './IntelligenceDao.mts';
import { NotificationDao } from './NotificationDao.mts';
import { NotificationListenerService } from './NotificationListenerService.mts';
import { ReminderService, parseDueDate } from './ReminderService.mts';
import { MemoryRdbStore, reminderAgentManager } from './sdk-stubs.mts';

let passed = 0;
const failures: string[] = [];
function ok(cond: boolean, name: string, detail?: string): void {
  if (cond) { passed++; return; }
  failures.push(name + (detail ? ' -> ' + detail : ''));
}
function eq(actual: any, expected: any, name: string): void {
  ok(actual === expected, name, 'expected=' + JSON.stringify(expected) + ' actual=' + JSON.stringify(actual));
}

const ctx: any = {};
(globalThis as any).__ownerId = 'accA';
const store = new MemoryRdbStore();
(globalThis as any).__rdbStore = store;
await DatabaseHelper.getInstance()!.init(ctx);

const cols = store.raw('PRAGMA table_info(intelligence_item)').map((r: any) => r.name);
ok(cols.includes('has_action'), 'schema has has_action');
const versionRow: any = store.raw('PRAGMA user_version')[0];
eq(Number(versionRow.user_version), 12, 'schema user_version=12');

const listener = new NotificationListenerService();
await listener.ensureReady(ctx);

// ---- 发送人解析（A 阶段）----
const p1 = listener.parseSenderAndGroup('通知：明天下午3点交报告');
eq(p1.sender, '', 'sender 通知 不应落成人名');
const p2 = listener.parseSenderAndGroup('【竞赛通知】下周三下午16:00截止报名');
eq(p2.sender, '', '时间冒号前内容不应落成发送人');
const p3 = listener.parseSenderAndGroup('学习委员 王芳：后天下午两点半在学院办公室提交材料');
eq(p3.sender, '学习委员 王芳', '带空格的昵称可解析');
const p4 = listener.parseSenderAndGroup('16:00 开会');
eq(p4.sender, '', '纯时间行不解析发送人');

// ---- 12 条真实群消息全链路：消息 → 分类/抽取 → SQLite ----
const msgs = [
  { text: '@我 请注意明天交报告，收到请回复', cat: 'MENTION_ME', action: true, title: '交报告', dueEnd: '', loc: '' },
  { text: '@所有人 明天下午3点开会', cat: 'IMPORTANT', action: true, title: '开会', dueEnd: 'T15:00:00', loc: '' },
  { text: '明天下午3点前在A302提交期末实验报告，收到请回复', cat: 'MENTION_ME', action: true, title: '提交期末实验报告', dueEnd: 'T15:00:00', loc: 'A302' },
  { text: '明天下午3点前交实验报告', cat: 'OTHER', action: true, title: '交实验报告', dueEnd: 'T15:00:00', loc: '' },
  { text: '请交文件', cat: 'OTHER', action: true, title: '交文件', dueEnd: '', loc: '' },
  { text: '重要通知：请大家提交报告', cat: 'IMPORTANT', action: true, title: '提交报告', dueEnd: '', loc: '' },
  { text: '重要通知：本季度报告下周一截止', cat: 'IMPORTANT', action: false, title: '', dueEnd: '', loc: '' },
  { text: '我记得明天开会', cat: 'OTHER', action: false, title: '', dueEnd: '', loc: '' },
  { text: '请大家本周五前整理发到群里接龙', cat: 'TODO', action: true, title: '整理发到群里接龙', dueEnd: 'T23:59:59', loc: '' },
  { text: '下周三下午16:00前提交实验报告', cat: 'TODO', action: true, title: '提交实验报告', dueEnd: 'T16:00:00', loc: '' },
  { text: '学习委员 王芳：后天下午两点半在学院办公室提交材料', cat: 'TODO', action: true, title: '提交材料', dueEnd: 'T14:30:00', loc: '学院办公室' },
  { text: '明晚7点半开班会', cat: 'OTHER', action: true, title: '开班会', dueEnd: 'T19:30:00', loc: '' }
];
for (const m of msgs) {
  await listener.ingestManual(m.text, '微信', 'manual');
}

const rows = store.raw(
  'SELECT i.*, n.content AS raw_content FROM intelligence_item i JOIN notification_item n ON i.notification_id = n.id ORDER BY i.id'
);
eq(rows.length, msgs.length, '12 条消息全部入库');
for (let i = 0; i < msgs.length; i++) {
  const exp = msgs[i];
  const row: any = rows.find((r: any) => r.raw_content === exp.text);
  ok(!!row, '消息已入库: ' + exp.text);
  if (!row) continue;
  eq(row.category, exp.cat, '分类[' + exp.text + ']');
  eq(Number(row.has_action), exp.action ? 1 : 0, 'has_action[' + exp.text + ']');
  eq(row.action_item || '', exp.title, 'action_item[' + exp.text + ']');
  eq(row.location || '', exp.loc, 'location[' + exp.text + ']');
  if (exp.dueEnd) {
    ok(String(row.due_time || '').endsWith(exp.dueEnd), 'due_time[' + exp.text + ']', 'got=' + row.due_time);
    ok(!String(row.due_time || '').endsWith('T23:59:59') || exp.dueEnd === 'T23:59:59', 'HH:mm 不应落 23:59 兜底[' + exp.text + ']', 'got=' + row.due_time);
  }
  ok(String(row.summary || '').length > 0 && row.summary !== exp.text, 'summary 非空非原文[' + exp.text + ']', 'got=' + row.summary);
}

// ---- B 阶段：待办查询 / 统计按 has_action ----
const dao = new IntelligenceDao();
const todos = await dao.getTodosSorted();
const expectedTodos = msgs.filter((m) => m.action).length;
eq(todos.length, expectedTodos, 'getTodosSorted 命中所有可执行任务（含 @我/重要/其他）');
ok(todos.every((t: any) => t.hasAction === true), '待办列表每行 hasAction=true');
const stats: any = await dao.getStats();
eq(stats.todoCount, expectedTodos, 'getStats.todoCount 按 has_action 统计');

// ---- 自动提醒：只给 hasAction + future due 的任务挂提醒，数量与库一致 ----
const now = Date.now();
const expectedRemind = rows.filter((r: any) => Number(r.has_action) === 1 && Number(r.is_completed) === 0 && r.due_time
  && parseDueDate(r.due_time) !== null && parseDueDate(r.due_time)!.getTime() > now).length;
ok(expectedRemind >= 5, '至少 5 条可执行且有未来截止时间的任务', 'expected=' + expectedRemind);
eq(reminderAgentManager.active.size, expectedRemind, '自动提醒池数量 = 可执行且未来截止数');
eq(reminderAgentManager.published.length, expectedRemind, '自动提醒每待办只发布一次');
const infoRow = rows.find((r: any) => r.raw_content === '重要通知：本季度报告下周一截止');
ok(!!infoRow && Number(infoRow.has_action) === 0, '纯公告 has_action=0');
ok(!Array.from(reminderAgentManager.active.values()).some((req: any) => String(req.title).includes('本季度报告')), '纯公告不挂提醒');

// ---- ReminderService 幂等：重复 schedule 不留孤儿提醒 ----
const reminder = ReminderService.getInstance();
const todo42 = { todoId: 4242, title: '幂等验证', dueTime: '2030-01-01T09:00:00', location: '', summary: '幂等验证' };
const r1 = await reminder.scheduleForTodo(ctx, todo42, false);
const r2 = await reminder.scheduleForTodo(ctx, todo42, false);
ok(r1.ok && r2.ok && r1.reminderId > 0 && r2.reminderId > 0, '两次 schedule 均成功');
ok(r1.reminderId !== r2.reminderId, '第二次发布了新 reminderId');
ok(reminderAgentManager.cancelled.includes(r1.reminderId), '第二次发布前取消旧 reminderId');
const activeFor42 = Array.from(reminderAgentManager.active.values()).filter((req: any) => String(req.title).includes('幂等验证'));
eq(activeFor42.length, 1, '系统提醒池同一待办只保留 1 条');
const cancelRes = await reminder.cancelForTodo(ctx, 4242);
ok(cancelRes.ok, 'cancelForTodo 成功');
const afterCancel42 = Array.from(reminderAgentManager.active.values()).filter((req: any) => String(req.title).includes('幂等验证'));
eq(afterCancel42.length, 0, '取消后无孤儿提醒残留');

// ---- 跨账号去重：同文本 accB 不被 accA 的 notification_id 误杀 ----
(globalThis as any).__ownerId = 'accB';
const listenerB = new NotificationListenerService();
await listenerB.ensureReady(ctx);
const beforeRows = store.raw('SELECT COUNT(*) AS c FROM notification_item')[0].c;
await listenerB.ingestManual(msgs[0].text, '微信', 'manual');
const afterRows = store.raw('SELECT COUNT(*) AS c FROM notification_item')[0].c;
eq(Number(afterRows), Number(beforeRows) + 1, 'accB 导入与 accA 相同文本不被去重误杀');
const ownerRows = store.raw('SELECT owner_account_id, COUNT(*) AS c FROM intelligence_item WHERE summary LIKE ? GROUP BY owner_account_id', ['%交报告%']);
ok(ownerRows.some((r: any) => r.owner_account_id === 'accB' && Number(r.c) >= 1), 'accB 提炼记录写入 accB 名下');

// ---- DB v11 → v12 迁移：老 TODO 行回填 has_action=1 ----
(globalThis as any).__ownerId = 'accA';
const oldStore = new MemoryRdbStore();
oldStore.exec(\`CREATE TABLE intelligence_item (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  notification_id INTEGER NOT NULL,
  category TEXT NOT NULL,
  summary TEXT,
  action_item TEXT,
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
  owner_account_id TEXT NOT NULL DEFAULT ''
)\`);
oldStore.exec("INSERT INTO intelligence_item (notification_id, category, summary, action_item, timestamp, owner_account_id) VALUES (1, 'TODO', '旧待办', '旧待办', 1, 'accA')");
oldStore.exec("INSERT INTO intelligence_item (notification_id, category, summary, action_item, timestamp, owner_account_id) VALUES (1, 'IMPORTANT', '旧公告', '', 2, 'accA')");
oldStore.exec('PRAGMA user_version = 11');
(globalThis as any).__rdbStore = oldStore;
(DatabaseHelper as any).instance = null;
await DatabaseHelper.getInstance()!.init(ctx);
const migRows = oldStore.raw('SELECT category, has_action FROM intelligence_item ORDER BY id');
eq(Number(migRows[0].has_action), 1, '老 TODO 行迁移后 has_action=1');
eq(Number(migRows[1].has_action), 0, '老 IMPORTANT 行迁移后 has_action=0');
eq(Number((oldStore.raw('PRAGMA user_version')[0] as any).user_version), 12, '老库 user_version 升到 12');

console.log('PASS ' + passed + ' assertions' + (failures.length > 0 ? '\\nFAIL ' + failures.length + ':\\n' + failures.join('\\n') : ''));
if (failures.length > 0) process.exit(1);
`);

  const result = spawnSync(
    process.execPath,
    ['--experimental-sqlite', '--experimental-transform-types', '--no-warnings', join(tmp, 'test.mts')],
    { encoding: 'utf8' }
  );
  process.stdout.write(result.stdout || '');
  process.stderr.write(result.stderr || '');
  if (result.status !== 0) {
    process.exitCode = 1;
  }
} finally {
  rmSync(tmp, { recursive: true, force: true });
}