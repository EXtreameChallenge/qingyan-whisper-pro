# 鸿蒙 7（HarmonyOS 7 / API 26）P0/P1 特性审计 — Whisper Pro 2.3.0

- 日期：2026-12-18
- 基线：`feat/huawei-account-login` 2.3.0 收口提交（`compileSdkVersion` / `targetSdkVersion` = `26.0.0`）
- 判定口径：**已实现** = 代码落点存在 + 编译通过；**本次补齐** = 2.3.0 收口新增并编译通过；**待用户配置** = 需 AGC/签名/域名等本人操作；**边界/不做** = 平台限制或个人开发者不可行。
- 纪律：所有「已实现/补齐」只代表 **BUILD PASS**；无真机/模拟器实测，运行效果一律 **NOT VERIFIED**。

## 一、总览

| 特性 | 等级 | 状态 | 证据/落点 | 备注 |
|---|---|---|---|---|
| 沉浸光感（UIMaterial / ImmersiveMaterial） | P0 | 已实现 + 2.3.0 收口修复 | `module.json5` metadata `ohos.arkui.UIMaterial.state=enable`；`Index.ets` `detectMaterial()` 三段探测（`deviceInfo.apiAvailable('26.0.0')` → `getMaterialInfo().state !== DISABLE` → try 构造 `ImmersiveMaterial`）+ `barFloatingStyle.systemMaterial` 条件挂载 + `.barBackgroundColor` 主题实色兜底 | 修复 2.2.0 审查 R9「恒 false 且 Dock 无兜底」；低算力/老设备自动走实色 |
| 应用接续（Continuation） | P0 | 已实现 | `module.json5` `continuable: true` + `continueType`；`EntryAbility.onContinue` 传草稿；`ContinuationStateService`；`EntryAbility.restoreContinuation` 恢复 | 需同华为账号组网设备实测（NOT VERIFIED） |
| 通知渠道 / 分组 / 角标 / 频次 | P1 | 2.3.0 补齐 | `NotificationPushService.ets`：`ensureSlots()` 显式 `addSlot(SOCIAL_COMMUNICATION / SERVICE_INFORMATION)`；全部 4 类通知 `groupName: 'whisper_pro_alerts'`；@我/待办/重要 `badgeNumber: 1`；`EntryAbility.onForeground` `setBadgeNumber(0)` 清角标 | 频次：系统按 SlotType level 管控 + 既有 `shouldPush()` 安静时段；`SlotType` 无独立 REMINDER（SDK 注释） |
| 锁屏 / 负一屏卡片 | P1 | 边界（未做） | 现有 `FormAbility` + 桌面卡片配置（`form_config.json`）仅桌面场景 | 负一屏/锁屏需在 `form_config.json` 声明对应场景并受系统白名单/审核约束；个人开发者可行性未核实（NOT VERIFIED），不擅自扩大权限，列为后续项 |
| Share Kit 分享（接出/接入） | P0 | 已实现（接入侧） | `EntryAbility` 处理 `ohos.want.action.sendData`，`systemShare.getSharedData` 解析 `general.text`；`module.json5` skills | 接出分享（`systemShare.ShareController`）未接，如需分享单条情报再评估 |
| App Linking 深链 | P1 | 待用户配置 | — | 需 AGC 配置域名 + `module.json5` `appLinking` 校验站点 `/.well-known/applinking.json` + 签名指纹；见 `docs/USER-ACTIONS-2.3.0.md`。未配置前走既有 `targetPage` / `shortcutAction` 参数跳转 |
| 语音输入 / 朗读（CoreSpeechKit） | P0 | 已实现 | `VoiceInputService.ets`（ASR 端侧 `online:1`）、语音朗读服务；权限 `MICROPHONE` | 2.3.0 收口补 `describeAsrError()` 离线边界降级文案（缺离线模型 → 提示改用键盘输入） |
| 桌面快捷方式 | P1 | 已实现 | `module.json5` 引用 `shortcuts_config.json`；`EntryAbility.resolveTargetPage` 处理 `shortcutAction=record|todos|calendar` | — |
| 服务卡片（FormAbility） | P0 | 已实现 | `formability/FormAbility.ets` + 卡片配置 | 数据隔离后卡片进程通过 `data_scope_store` Preferences 恢复 owner（静态可推，运行 NOT VERIFIED） |
| 系统符号无障碍（SymbolGlyph / 语义词） | P1 | 部分实现 | `SymbolGlyph` 广泛使用；`EmptyState`/`ErrorState`/`WideNavigationRail` 等 | 逐页 `accessibilityText`/`accessibilityLevel` 未全量核查；列为 P1 遗留清单，不阻塞 2.3.0 |
| 通知监听 → 自动提醒联动 | P0 | 2.3.0 补齐 | `NotificationListenerService.triggerAIExtract` + `scheduleAutoReminders()`（`allowPrompt=false` 不弹授权框） | 2.2.0 审查 R7 |
| 待办完成/删除 → 取消提醒+日历 | P0 | 2.3.0 补齐 | `TodoSideEffectService.clearTodoSideEffects` 被 `TodoPage`/`TodoDetail` 调用 | 2.2.0 审查 R8 |
| 账号数据隔离 | P0 | 2.3.0 补齐 | `utils/DataScope.ets` + DB v11 `owner_account_id` + 三 DAO 过滤 + `AccountService`/`EntryAbility` 驱动 | 2.2.0 审查 R2 |
| 意图共享（IntentsKit / 小艺建议） | P1 | 边界（不登记） | `InsightShareService.ets` 端侧 `shareIntent` 保留，失败静默降级 | 个人开发者无法在意图框架平台登记 `RecordIntelligence`，不伪造 `insight_intent.json`；小艺建议展示效果 NOT VERIFIED |

## 二、2.3.0 收口新增/修复明细

1. **通知监听自动挂提醒（R7）**：`AIExtractService.processNotifications` 返回 `insertedIds`；`NotificationListenerService` 对新增的 `TODO && !isCompleted && dueTime.trim() !== ''` 调 `ReminderService.scheduleForTodo(ctx, input, false)`；单条 try/catch 不阻断主链路。`ReminderService`/`CalendarLinkService` 上下文放宽为 `common.Context`，`allowPrompt=false` 时不弹通知授权框。
2. **完成/删除联动取消（R8）**：新增 `TodoSideEffectService`（`cancelForTodo` + `removeFromCalendar`）；`TodoPage`（勾选完成 / 专注完成 / 删除）与 `TodoDetail`（标记完成）全部接入。
3. **账号数据隔离（R2）**：
   - DB 10 → 11：`notification_item` / `intelligence_item` / `chat_message` 新增 `owner_account_id TEXT NOT NULL DEFAULT ''`（仅 ADD COLUMN，幂等保留旧数据）+ 3 个 owner 复合索引；
   - `DataScope`：owner = 登录账号 `accountId`（本地或 `hw_` 华为档案）/ 未登录 `'guest'`；owner 持久化 `Preferences('data_scope_store')` 供 Extension/Form 独立进程恢复；首次账号登录一次性认领 `owner_account_id=''` 的历史数据（`legacy_claimed`）；
   - 三 DAO 读写按 owner 过滤/写入（`existsByNotificationId` 保持全局去重）；`deleteAll` 只删当前 owner；
   - `AccountService`：`register/login/loginWithHuawei/reloginFromStore` → `bindOwner(accountId)`；`logout` → `guest`；`cancelAccount` → `deleteAllForOwner(accountId)` + `guest`；`clearSession` → `guest`；
   - `EntryAbility.onCreate` 初始化账号并恢复会话（在 DB/Settings 之后，非阻塞）。
4. **Dock 材质（R9）**：`detectMaterial()` 真实三段探测；`systemMaterial` 条件挂载；`.barBackgroundColor` 实色兜底；`materialAvailable` 改 `@Local`。
5. **ASR 离线边界（R3）**：`VoiceInputService.describeAsrError()` 中文降级提示；头注释写明 `online:1` = 系统预置端侧模型、非联网、缺模型提示键盘输入。
6. **意图共享口径（R4）**：`InsightShareService` 头注释写明个人开发者不登记、不伪造 `insight_intent.json`、失败静默降级。
7. **批量导入全量挂提醒（R11）**：`Index` 批量粘贴按导入前后 id 差集，为本批全部新增 TODO 挂提醒（不再仅最新一条）。
8. **通知分组/渠道/角标（鸿蒙 7 P1）**：`NotificationPushService.ensureSlots()` + `groupName` + `badgeNumber`；`EntryAbility.onForeground` 清角标。

## 三、未做 / 边界 / 遗留

- 负一屏/锁屏卡片：需 `form_config.json` 场景声明与系统约束评估，未核实个人开发者可行性 → 不做，列入 backlog。
- App Linking：需 AGC 域名 + `applinking.json` + 签名指纹 → 列用户操作。
- 全量无障碍标注：仅确认 `SymbolGlyph` 与核心空态/错误态已有语义；逐页 `accessibilityText` 未全量补齐 → P1 遗留。
- 运行期验证：`hdc list targets` 输出 `[Empty]`（2026-12-18 重试），无模拟器/真机 → 所有运行时效果 **NOT VERIFIED**。
- 构建证据：`_workspace/.workbuddy\build-230-3.log`（BUILD SUCCESSFUL，exit 0），HAP 7,809,084 B，SHA-256 `4BD06B1366633EBD3490F0B58A6B2767377473982FE412CFB701AF5F91605C76`。