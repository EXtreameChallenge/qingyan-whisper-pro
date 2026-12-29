# Whisper Pro 2.3.0 收口执行计划（PLAN-2.3.0-CLOSURE）

- 制定日期：2026-12-18
- 仓库：`D:\Project\OpenSourcePlan\QingyanWhisperPro_WORK_20261211`（标准版仓库只读、不动）
- 基线：`feat/huawei-account-login` @ `11fb543`（2.3.0，含 2.2.0 `abdd947` 全部提交；`main` 为其祖先 `e896b26`）
- 授权：用户已明确「制定详细执行计划并直接执行，不用等确认；只有 AGC 登录/验证码/真实 client_id/SHA-256 指纹等必须本人操作的事项除外」
- 纪律：客观门禁；无证据事项一律 NOT VERIFIED；执行者与验收者分离（本计划由执行方落地，最终转独立复核清单）

---

## 阶段总览（串并行）

| 阶段 | 目标 | 串/并行 | 客观门禁（必须全部满足） |
|---|---|---|---|
| P0 | 本计划落盘 | 串行 | `docs/PLAN-2.3.0-CLOSURE.md` 存在且含阶段/文件/门禁/证据 |
| P1 | 2.2.0 CONDITIONAL 5 项修复 + 2.3.0 合规收口 | 串行（同一批源码文件互相耦合） | ① 5 项各有代码落点 + 文档口径；② `hvigorw assembleHap` BUILD SUCCESSFUL（exit 0，日志 `_workspace/.workbuddy\build-230-*.log`）；③ 编译产物 `module.json`/`module.json5` 权限与 client_id 占位核对通过 |
| P2 | 构建 / 纯函数断言自测 / 运行时尝试 | 串行 | ① 构建日志 0 ERROR；② Node 断言测试 exit 0 并落日志；③ hdc `list targets` 结果如实记录（无设备 → RUNTIME NOT VERIFIED） |
| P3 | 鸿蒙7 P0/P1 特性审计 + 手表方案映射 + 合规/用户操作清单 | 并行（文档互不覆盖） | ① `docs/HARMONYOS7-FEATURES-2.3.0.md`（逐项：已实现/未实现/个人开发者可行性/证据路径）；② 手表方案映射入 CHANGELOG；③ `docs/USER-ACTIONS-2.3.0.md` 需用户本人操作清单；④ 隐私政策 v1.1、README/AGENTS 与实现一致 |
| P4 | 发布分支合并 + 最终总检查 | 串行 | ① `release/2.3.0` 分支存在且 = 收口提交；② `main` fast-forward 到收口提交并推 `gh`；③ `feat/v2.2.0-optimization` 仍为 `abdd947`；④ 标准版 `git status --short` 无 ` M` 改动；⑤ 最终总检查报告落盘 `_workspace/.agent-collaboration/reports/pro-2300-closure-report.md` |

---

## P1 详细任务与改动文件

### A1 通知监听路径自动挂提醒（NotificationListenerService → ReminderService 联动）
- **根因**：`AIExtractService.processNotifications()` 返回 void，`NotificationListenerService.triggerAIExtract()` 提炼后只 `notifyDataChanged()`，新入库 TODO 不会调 `ReminderService.scheduleForTodo`。
- **改动**：
  - `services/ReminderService.ets`：上下文类型 `common.UIAbilityContext` 放宽为 `common.Context`（Preferences 读取只需 Context）；`scheduleForTodo(context, todo, allowPrompt: boolean = true)`，`allowPrompt=false` 时不调用 `requestEnableNotification`（ExtensionAbility 无 UI，不能弹窗），未开启直接返回失败。
  - `ai/AIExtractService.ets`：`processNotifications/apiProcess/mockProcess` 返回本次新插入的 `intelligence_item.id` 数组。
  - `services/NotificationListenerService.ets`：`ensureReady(context)` 缓存 context；`triggerAIExtract` 收集新 id → `intelligenceDao.getById(id)` → 对 `category===TODO && !isCompleted && dueTime.trim()!==''` 调 `ReminderService.scheduleForTodo(ctx, input, false)`，单条 try/catch 静默不阻断。
- **门禁**：代码落点存在；`scheduleForTodo` 调用方含 `NotificationListenerService`；构建通过。

### A2 待办完成/删除联动取消提醒与日历事件
- **改动**：
  - 新增 `services/TodoSideEffectService.ets`：`clearTodoSideEffects(context, todoId)` —— 先 `ReminderService.cancelForTodo`，再 `CalendarLinkService.removeFromCalendar`，两者各自 try/catch，永不抛穿。
  - `services/CalendarLinkService.ets`：`removeFromCalendar/getEventId/isInCalendar/ensureContext/readEventId/removeKey/getPref` 上下文放宽为 `common.Context`（`addTodoToCalendar` 仍需 UIAbilityContext 申请权限，保持）。
  - `pages/TodoDetail.ets` `toggleCompleted()`：标记完成（next=true）后调用 `clearTodoSideEffects`；`pages/TodoPage.ets` 的 `toggleCompleted`（列表勾选完成）、`finishFocus`（专注完成）、`doDelete`（删除）三处完成后调用 `clearTodoSideEffects`。
- **门禁**：`TodoDetail`/`TodoPage` 命中 `clearTodoSideEffects`；构建通过。

### A3 账号数据隔离
- **方案（保守、可落地）**：同一 SQLite 库内按 `owner_account_id` 行级隔离：
  - 账号 key：登录态账号 `accountId`（本地账号或 `hw_` 华为映射档案）；未登录 = `guest`；
  - DB 版本 10 → 11：`notification_item` / `intelligence_item` / `chat_message` 三表新增 `owner_account_id TEXT NOT NULL DEFAULT ''`（仅 ADD COLUMN，不删数据，幂等）；
  - 旧数据认领（首次登录）：首次有账号登录时，把 `owner_account_id=''` 的历史数据一次性认领到该账号（Preferences `scope_owner_store.legacy_claimed=true`），此后其他账号看不到；未登录（guest）只看到 `owner_account_id='guest'` 的新数据；
  - DAO 层：`IntelligenceDao` / `ChatMessageDao` / `NotificationDao` 的读写按 `DataScope.getOwnerId()` 过滤/写入（去重查询 `existsByNotificationId` 保持全局，避免跨账号重复入库；`AccountService` 的 `local_account`/`external_account_mapping` 为全局身份表不隔离）；
  - 会话驱动：`AccountService` 在 `register/login/loginWithHuawei/reloginFromStore` 成功后调 `DataScope.bindOwner(context, accountId)`；`logout`/`cancelAccount` 后 `DataScope.bindOwner(context, 'guest')`；`cancelAccount` 时仅删除该账号数据（DataScope 提供 `deleteAllForOwner(owner)`）；
  - 启动：`EntryAbility.onCreate` 调 `accountService.init(context)` + `reloginFromStore()` 使数据范围先于 UI 生效。
- **文件**：新增 `utils/DataScope.ets`；改 `database/DatabaseHelper.ets`、`database/IntelligenceDao.ets`、`database/NotificationDao.ets`、`database/ChatMessageDao.ets`、`services/AccountService.ets`、`entryability/EntryAbility.ets`、`services/NotificationListenerService.ets`（ensureReady 里 `DataScope.init`）。
- **门禁**：DB_VERSION=11；三表 REQUIRED_COLUMNS 含 `owner_account_id`；DAO SQL 命中 `owner_account_id`；构建通过。

### A4 Dock 材质运行期降级路径（不再存疑）
- **现状**：SDK 已是 API 26（`build-profile.json5` compileSdkVersion 26.0.0），`@ohos.arkui.uiMaterial.d.ts` 提供 `getMaterialInfo()` / `MaterialState` / `ImmersiveMaterial`，`@ohos.deviceInfo.d.ts` 提供 `apiAvailable()`；`Index.detectMaterial()` 仍恒 false（ENV-FIX 旧注释遗留）。
- **改动** `pages/Index.ets`：
  - `detectMaterial()`：`if (!deviceInfo.apiAvailable('26.0.0')) → false`；`uiMaterial.getMaterialInfo().state === uiMaterial.MaterialState.DISABLE → false`；try 构造 `new uiMaterial.ImmersiveMaterial({ style: THIN })` 成功 → true；任何异常 → false；
  - `materialAvailable` 改为 `@Local`；
  - `barFloatingStyle` 的 `systemMaterial` 改为条件表达式：`this.materialAvailable ? new uiMaterial.ImmersiveMaterial({...}) : undefined`；并加 `.barBackgroundColor(this.materialAvailable ? Color.Transparent : $r('app.color.color_bg_card'))` 实色兜底。
- **门禁**：`Index.ets` 命中 `deviceInfo.apiAvailable`、`getMaterialInfo`、`materialAvailable ?`；构建通过。

### A5 ASR 离线边界与意图共享登记口径
- **ASR**：`VoiceInputService.start` catch 中新增 `describeAsrError(err)`：把离线引擎不可用（未安装系统语音识别离线模型 / 设备不支持）映射为明确中文提示（经 `onState('error', ...)` 回传 UI），不静默失败；服务头注释写明 `online:1` = 端侧离线、无需 INTERNET、缺模型时降级为「提示 + 键盘输入」。
- **意图共享**：R4 调研结论为 Intents Kit 意图登记仅企业开发者开放；个人开发者无法在平台登记 `RecordIntelligence`，因此**不伪造登记文件**：代码保留 `shareIntent` 端侧调用并在回调失败（如 1000101101）静默降级；在 `InsightShareService` 头部注释、`docs/CHANGELOG-2.3.0.md`、`README.md` 写明边界与后续接入点（企业资质后：AGC 登记意图 + `insight_intent.json` + module 声明）。

### B 2.3.0 华为账号（保守收口）
- 默认「新建隔离」已实现（`external_account_mapping` + `hw_` 档案，不合并旧本地账号）；
- 合规：隐私政策 v1.1 已改写（SDK 披露、联网说明、注销/撤销授权入口）；`module.json5` 权限 `INTERNET`+`GET_NETWORK_INFO` 与 client_id 占位；AGC 隐私声明「设备权限调用」须与包内一致（写入用户操作清单）；
- 文档：README/AGENTS/CHANGELOG 已同步，本轮补「2.3.0 收口」章节 + 用户操作清单。

### C 鸿蒙 7 P0/P1 特性审计（P3）
- 已实现证据（静态）：沉浸光感（`ohos.arkui.UIMaterial.state=enable` + `ImmersiveMaterial`）、应用接续（`continuable`+`continueType`+`ContinuationStateService`）、分享入口（`ohos.want.action.sendData` skills）、桌面快捷方式、服务卡片（`FormAbility`）、语音输入/朗读（CoreSpeechKit）、系统符号无障碍（`SymbolGlyph` label）。
- 待补/边界（写入审计文档，能安全补齐的补）：Notification Kit 渠道/分组/角标/频次、Share Kit + App Linking（需域名与签名登记，个人主体可做但需 AGC 配置，列用户操作）、锁屏/负一屏卡片（需 Form 场景配置，非必须）、基础无障碍属性逐页核查（列 P1 清单）。
- 产出：`docs/HARMONYOS7-FEATURES-2.3.0.md`。

### D 手表方案（GT4 小表盘 5.0.0.88 → Lite Wearable）
- 沿用 R6 复核结论，落地映射：代理提醒（`ReminderService` 已实现，系统自动同步到手表通知）+ 系统通知同步（系统能力，无需代码）+ 日历同步（`CalendarLinkService` 已实现，已登录华为账号/系统日历同步）+ 可选 Wear Engine 模板通知（需用户本人在 AppGallery Connect 申请「设备基础信息+消息通知」，不写死假代码）；不做表端应用，不申请 `SUBSCRIBE_NOTIFICATION`。写入 `docs/CHANGELOG-2.3.0.md` 与最终报告。

### E 分支与版本
- 版本 2.3.0 / 2300000（已改）；本轮完成后统一收口提交 → 建 `release/2.3.0` → `main` fast-forward 到该提交 → 推 `gh`（feat 分支 + release + main）；`feat/v2.2.0-optimization` 保持 `abdd947` 不动；标准版仓库不改。

### F 验收证据清单
1. 构建日志 `_workspace/.workbuddy\build-230-2.log`（及后续失败迭代日志）BUILD SUCCESSFUL；
2. HAP 大小 + SHA-256；
3. 编译产物 `module.json` 权限/client_id 核对；
4. Node 断言自测 `scripts/selftest/run-message-split-test.mjs` exit 0 + 日志 `_workspace/.workbuddy\selftest-*.log`；
5. `hdc list targets` 输出（预期为空 → 运行时 NOT VERIFIED）；
6. `git log`/`git branch --show-current`/`git ls-remote gh` 输出；
7. 独立复核清单与最终总检查报告 `_workspace/.agent-collaboration/reports/pro-2300-closure-report.md`。

### G 需用户本人操作（不阻塞代码收口）
见 `docs/USER-ACTIONS-2.3.0.md`：AGC 创建同包名应用、SHA-256 指纹配置、替换 `client_id`、AGC 隐私声明/权限一致配置、备案口径确认、真机安装验证（含华为账号登录授权页验证码）。