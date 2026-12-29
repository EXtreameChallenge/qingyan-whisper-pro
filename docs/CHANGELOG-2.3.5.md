# CHANGELOG 2.3.5（2300005）

> 类型：架构修复（先 A 止血 → 再 B 治本），基于 Superpowers systematic-debugging 实测结论
> 基线：2.3.4 工作区（2300004，含 V7 未提交改动；本批只改与「可执行任务」链路相关的文件，不混入 V7 改动）
> 运行态边界：本轮未连接模拟器/真机，UI 实拍与系统代理提醒运行时为 **NOT VERIFIED**

## A 阶段：先止血

1. **提醒幂等（`services/ReminderService.ets`）**
   - `scheduleForTodo` 发布新提醒前先读取 `rem_<todoId>` 旧 ID 并 `cancelReminder`，再覆盖保存；重复设置不再残留无法取消的孤儿提醒。
2. **跨账号去重（`database/NotificationDao.ets`）**
   - `existsByNotificationId` 的 SQL 与参数补上 `owner_account_id = ?`，同文本消息切账号后不再被误判重复丢弃。
3. **发送人解析统一（`utils/MessageSplitter.ets` → `services/NotificationListenerService.ets`）**
   - 导出 `isStopWord` / `isValidSenderName` / `parseSenderName`；`parseSenderAndGroup` 复用同一解析。
   - 支持「学习委员 王芳：」带一个空格的昵称；排除纯数字、时间冒号（`16:00`）、含「周/点/上午/下午/截止」的时间句与公告停用词；`通知：…`、`【竞赛通知】下周三下午16:00截止…` 不再落出假发送人。
4. **时间解析（`ai/RuleClassifier.ets`）**
   - 时间正则补「两」（`明天两点`）、`HH:mm` / `HH：mm`（`下周三下午16:00` 不再落 23:59:59 兜底）；
   - 日期词补 `今晚/明晚/明早/今早` 并带默认时段；保留既有冻结口径（如 `上午12点 → 00:00`）。
5. **地点抽取（`ai/RuleClassifier.ets` / `ai/SmartRefiner.ets`）**
   - `extractLocation` 改为「显式地点前缀 → 介词+场所词 → 房间号（A302）→ 兜底剥离前缀」，不再吞出 `题报告初稿到学院办公室`、`九点在图书馆三楼会议室`；
   - 清洗器同步改为非贪婪地点正则并补 `在A302` 房间号剥离。
6. **摘要人名短路（`ai/SmartRefiner.ets`）**
   - `refineSummary` 中 `person` 只在已有事实时作为补充，不再独占摘要导致摘要只剩「李四」。
7. **首页 Dock 遮挡（`pages/Index.ets`）**
   - 单栏首页 List 底部改为真实 Dock 占位内边距（`dockBottom + TAB_BAR_HEIGHT + 12`），空态与短列表不再被悬浮 Dock 盖住。
8. **品牌残留（`services/AppLockService.ets`）**
   - 生物识别弹窗标题 `验证身份以解锁轻言` → `验证身份以解锁 Whisper Pro`；主源码 `轻言` 扫描为 0。

## B 阶段：治本（`category` 与可执行任务解耦）

1. **模型与数据库**
   - `models/IntelligenceItem.ets` 新增 `@Trace hasAction: boolean = false`；
   - `DatabaseHelper.ets` `DB_VERSION` 11 → 12，`REQUIRED_COLUMNS` / `createTables` / 索引补 `has_action`，迁移时回填 `UPDATE intelligence_item SET has_action = 1 WHERE category = 'TODO' AND has_action = 0`；
   - `IntelligenceDao.ets` 的 `insert`、`rowToItem`、`getTodosSorted`（`WHERE has_action = 1`）、`getStats.todoCount`、`updateTodoFields` 全部改按 `has_action`。
2. **可执行任务独立判定（`ai/RuleClassifier.ets`）**
   - 新增 `detectActionableTask(content, dueTime)`：复用 D-009 守卫（的/否定/已完成/名词化/接收宾语等），补广动作词与 `开班会`，排除纯公告（已发布/截止）、回忆转述（我记得/昨天）、吐槽与名词化；
   - `classifyByRules` 及 D-009 冻结语义不变，128 条既有断言继续全过。
3. **提炼服务（`ai/AIExtractService.ets`）**
   - 所有非 `IGNORE` 消息都运行时间/地点/`detectActionableTask` 抽取；`hasAction = category === TODO || detectActionableTask(...)`，只有可执行才写 `actionItem`，纯情报 `actionItem=''` 但保留 `dueTime` 作为情报字段；
   - API 分支同样写 `hasAction`。
4. **标题抽取重写（`ai/SmartRefiner.ets`）**
   - 不再从最早动词位置截 8 字：按分句取完整动作短语，支持「把/将+宾语+动词」「报名表提交 → 提交报名表」语序还原，超长才截 16 字；
   - 新增 `整理`、`开班会` 等动作词，补 `在提交` 残留介词清理与模态词/时间词不误倒装。
5. **下游统一按 `hasAction`**
   - `NotificationListenerService.scheduleAutoReminders`、`Index.ingestMessages` 自动提醒条件、`Index.filterByTab` 待办标签、首页 `computeDueHint`/`isOverdue`/卡片标签、`ChatPage.structuredHits`（并新增结构化结果去重）、`formability/FormAbility.ets`、`InsightsPage` 待办统计、`AIExtractService.generateDailyBrief` 全部改看 `hasAction`；
   - 手工新建待办（`ChatPage` 助理落待办、`CalendarPage` 日程、`TodoDetail` 拆解步骤）统一写入 `hasAction = true`。

## 测试与证据

- `node scripts/selftest/run-rule-engine-tests.mjs` → **PASS 134**（原 128 条既有规则测试全过 + 新增 `ActionableTaskTest.test.ets` 6 组用例）
- `node scripts/selftest/run-pipeline-e2e-test.mjs` → **PASS 112 assertions**（生产 MessageSplitter → NotificationListenerService → AIExtractService → 生产 DAO/真实 SQLite 内存库 → 待办/统计/自动提醒 → ReminderService 幂等/取消 → 跨账号去重 → DB v11→v12 迁移回填）
- `node scripts/selftest/run-message-split-test.mjs` → **PASS 44 assertions**
- `node scripts/selftest/run-product-consistency-test.mjs` → 2.3.5 提交快照（HEAD 版测试脚本）**PASS 22 assertions**；当前工作区含 V7 未提交的测试脚本扩展，实测 **PASS 31 assertions**。
- `hvigorw assembleHap`：`CompileArkTS`、`PackageHap` 均 Finished；末步 `SignHap` 因本机 `build-profile.json5` 明文口令报 `00303117`，hvigor 整体 `BUILD FAILED`（与代码无关的既有签名环境问题，**不得写成 BUILD SUCCESSFUL**）。

## 未验证（NOT VERIFIED）

- 模拟器/真机运行时：Dock 遮挡实拍、系统代理提醒真实弹出、首页/待办/AI 助理真机交互；本机未连接设备且 `hdc` 不在 PATH。
- 其余 V7 主题/暗色/平板矩阵与华为账号真实 AGC Client ID 登录仍为 NOT VERIFIED（见 HANDOFF.md）。
