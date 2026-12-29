# Whisper Pro 2.3.0 更新记录（华为账号登录 · Account Kit）

- 版本：2.2.0（2200000）→ **2.3.0（2300000）**
- 分支：`feat/huawei-account-login`（自 `feat/v2.2.0-optimization` 提交 `abdd947` 切出；2.2.0 分支与 `main` 均未改动）
- 研究依据：`_workspace/.workbuddy\research-1217c\R7-huawei-account-kit.md`（35 条官方链接逐条标注核实状态）

## 一、功能

1. **华为账号登录（个人开发者正规路径）**
   - 官方按钮组件 `LoginWithHuaweiIDButton`（`@kit.AccountKit`，`loginType: LoginType.ID`，`style: BUTTON_RED`）+ `LoginWithHuaweiIDButtonController`；
   - 协议勾选双保险：`setAgreementStatus(NOT_ACCEPTED/ACCEPTED)` + 按钮 `enabled(this.agreed && !this.busy)`；
   - 登录成功回调携带 `HuaweiIDCredential`（unionID / openID）；可选 `createAuthorizationWithHuaweiIDRequest()`（scopes `['openid','profile']`，`forceAuthorization=false`）拉取昵称/头像，失败不阻断；
   - 静默登录能力封装于 `HuaweiAccountService.silentLogin()`（`forceLogin=false`，当前 UI 未自动触发，避免「刚退出又被自动登回」；供后续按需启用）；
   - 错误码具名映射（`describeHuaweiAuthError`）：1001500001 指纹校验失败 / 1001502001 未登录华为账号 / 1001502005 网络错误 / 1001502009 内部错误 / 1001502012 用户取消 / 12300001 系统服务异常 / 1001500002 重复请求 / 1005300001 未同意协议，其余走通用兜底。
2. **UnionID 映射本地档案（不建云侧账号体系）**
   - `AccountService.doInit` 新增表 `external_account_mapping(external_type, external_id, local_account_id, bound_at)`，主键 `(external_type, external_id)`；
   - 首次登录：新建独立本地档案（账号名 `hw_` + SHA256("hw_"+unionID) 前 12 位十六进制，无本地密码）+ 写映射；
   - 再次登录：按 `(huawei_id, UnionID)` 查映射恢复对应档案；
   - 会话：Preferences `account_store` 增 `auth_source`（`local` / `huawei_id`），AppStorage 增 `accountAuthSource`；`reloginFromStore` 兼容旧数据（无 `auth_source` 视为 `local`）；
   - 默认「新建隔离」：不合并、不修改任何已有本地账号与 Asset 凭据（旧用户数据原样保留）。
3. **本地离线账号兜底（保留）**
   - 原登录/注册双 Tab 表单保持不变，位于华为账号按钮下方（「或使用本地账号（离线兜底）」分隔）；网络不可用 / 本机未登录华为账号 / 取消授权 / 指纹校验失败时均回退本地账号；
   - 华为账号来源的档案在 `changePassword` 被拒绝（无本地密码）；账号页隐藏「修改密码」入口并显示说明。
4. **退出登录 / 注销账号 / 撤销授权**
   - 退出登录：仅清本机会话（不动华为账号系统登录态）；
   - 注销账号（应用侧）：二次确认 → 删除 `external_account_mapping` 映射、Asset 凭据、`local_account` 档案并清会话；若当前为华为账号来源，再调用 `createCancelAuthorizationRequest()` 撤销本应用授权；
   - 注销不可恢复：同一 UnionID 再次登录将新建空档案。
5. **权限与配置**
   - `module.json5` `requestPermissions` 新增 `ohos.permission.INTERNET`、`ohos.permission.GET_NETWORK_INFO`（normal + system_grant，不弹窗）；
   - `module.json5` `metadata` 新增 `client_id` = `PLACEHOLDER_HUAWEI_CLIENT_ID`（**占位值**，须在 AGC 替换为真实 Client ID；value 必须字面量）；
   - 取消「纯单机、无 INTERNET」口径：改为「本地优先，仅华为账号登录/授权联网」。
6. **隐私合规**
   - `PrivacyPolicyPage`：引言、§一.3 账号标识（区分本地账号与华为账号 UnionID/OpenID/昵称头像、目的、SDK 披露：华为帐号 SDK / 华为软件技术有限公司、用户权利入口）、§二、§三 联网与共享说明全部改写；
   - 隐私政策版本 v1.0 → **v1.1**，更新日期 2026-12-09 → **2026-12-17**（`PrivacyConsent.ets`）；
   - README / AGENTS 口径同步。

## 二、改动文件

| 文件 | 类型 | 说明 |
|---|---|---|
| `entry/src/main/ets/services/HuaweiAccountService.ets` | 新增 | Account Kit 封装：按钮授权后取凭据、静默登录、profile、撤销授权、错误码映射 |
| `entry/src/main/ets/services/AccountService.ets` | 修改 | 映射表与读写、`loginWithHuawei`、`cancelAccount`、`auth_source` 会话、改密守卫 |
| `entry/src/main/ets/pages/AccountPage.ets` | 修改 | 华为登录按钮区+协议勾选、已登录来源展示、改密按来源隐藏、注销确认与撤销授权 |
| `entry/src/main/ets/pages/PrivacyPolicyPage.ets` | 修改 | 账号/联网/SDK 披露文案 |
| `entry/src/main/ets/utils/PrivacyConsent.ets` | 修改 | 政策版本 v1.1 / 2026-12-17 |
| `entry/src/main/module.json5` | 修改 | `client_id` 占位 metadata、INTERNET、GET_NETWORK_INFO |
| `AppScope/app.json5` | 修改 | 2.3.0 / 2300000 |
| `README.md`、`AGENTS.md` | 修改 | 联网与账号口径 |

## 三、验证状态

- **BUILD PASS**：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`，日志 `_workspace/.workbuddy\build-230-1.log`，BUILD SUCCESSFUL in 31 s 729 ms；未签名调试 HAP `entry\build\default\outputs\default\entry-default-unsigned.hap` 7,769,712 B，SHA-256 `D629C8BA2EDB3CB4B0B0D73D14E4AE7E2F18A893FF4EE095D911AE9CA8EE95C5`；
- 编译后 `module.json` 已核对含 `client_id`、`ohos.permission.INTERNET`、`ohos.permission.GET_NETWORK_INFO`；
- **RUNTIME PASS：NOT VERIFIED**（无真机/模拟器；未做按钮拉起、UnionID 返回、退出/注销链路实测）。

## 四、已知边界与未核实项

- `client_id` 为占位值：必须在 AGC（HarmonyOS 开发者中心）创建同包名 `com.notification.intelligence.pro` 应用、配置 SHA-256 证书指纹（调试/发布分别配置）并替换 `client_id`，真实登录才可能成功；
- **ID 登录是否必须显式声明 INTERNET / GET_NETWORK_INFO**：官方 ID 登录指南未列权限条目，本版按流程联网（错误码 1001502005）推断声明，需真机断网实测确认；
- **未上架包能否跑通真实授权**、Account Kit 是否收费、ArkTS 是否有独立 signOut、纯客户端读取 UnionID 是否触发 APP 备案：均未核实；
- 个人开发者**不可用**「一键登录（手机号 + UnionID）」与 `phone` scope（需企业开发者）；`email` scope 未核实；
- 纯客户端读 unionID 安全强度弱于官方推荐「Authorization Code → 服务端换 Token」链路，已在代码注释披露；
- 2.2.0 遗留风险（通知监听自动收录未挂提醒、完成/删除未联动取消提醒、账号未做数据隔离等）：**已在「2.3.0 收口」章节全部修复**（见下）。

---

## 五、2.3.0 收口（2026-12-18）

> 依据：`docs/PLAN-2.3.0-CLOSURE.md`（P0~P4 阶段计划与门禁）。目标：把 2.2.0 独立审查 CONDITIONAL 的 5 项待补全部修完，华为账号保守落地与合规/文档同步，补齐鸿蒙 7 P1 通知能力，收口到发布分支。

### 5.1 2.2.0 审查 CONDITIONAL 5 项修复

| 审查项 | 修复内容 | 落点 |
|---|---|---|
| R7 通知监听自动收录未挂提醒 | `AIExtractService.processNotifications` 返回本次新插入的 `insertedIds`；`NotificationListenerService.triggerAIExtract` 收集（含 pendingQueue 批次）→ 对 `TODO && !isCompleted && dueTime` 非空逐条调 `ReminderService.scheduleForTodo(ctx, input, false)`（Extension 无 UI，不弹通知授权框） | `services/NotificationListenerService.ets`、`ai/AIExtractService.ets`、`services/ReminderService.ets`（上下文 `common.Context` + `allowPrompt`） |
| R8 待办完成/删除未取消提醒与日历 | 新增 `TodoSideEffectService.clearTodoSideEffects(ctx, todoId)`（`cancelForTodo` + `removeFromCalendar`，各自 try/catch）；`TodoPage`（勾选完成 / 专注完成 / 删除）与 `TodoDetail`（标记完成）接入 | `services/TodoSideEffectService.ets`（新）、`pages/TodoPage.ets`、`pages/TodoDetail.ets`、`services/CalendarLinkService.ets`（上下文 `common.Context`） |
| R2 账号数据无隔离 | SQLite 行级隔离：DB 10→11，三张业务表新增 `owner_account_id TEXT NOT NULL DEFAULT ''`（幂等 ADD COLUMN，旧数据保留）+ owner 索引；`DataScope`（单例 + Preferences `data_scope_store` 持久化 + 首次账号登录一次性认领旧数据 `legacy_claimed`）；`IntelligenceDao` / `NotificationDao` / `ChatMessageDao` 读写按 owner 过滤/写入（`existsByNotificationId` 保持全局去重）；`AccountService`（register/login/loginWithHuawei/reloginFromStore → `bindOwner(accountId)`；logout/clearSession → `guest`；cancelAccount → `deleteAllForOwner(accountId)` + `guest`）；`EntryAbility.onCreate` 初始化账号并恢复会话；`NotificationListenerService.ensureReady` / `EntryAbility.drainShareQueue` 同步 `DataScope.init` | `utils/DataScope.ets`（新）、`database/DatabaseHelper.ets`、三个 DAO、`services/AccountService.ets`、`entryability/EntryAbility.ets`、`services/NotificationListenerService.ets` |
| R9 Dock 材质 `detectMaterial()` 恒 false 且无兜底 | SDK 已升 API 26，恢复真实三段探测：`deviceInfo.apiAvailable('26.0.0')` → `uiMaterial.getMaterialInfo().state !== MaterialState.DISABLE` → try 构造 `ImmersiveMaterial`；`materialAvailable` 改 `@Local`；`systemMaterial` 条件挂载；新增 `.barBackgroundColor(materialAvailable ? Transparent : color_bg_card)` 实色兜底 | `pages/Index.ets` |
| R3 ASR 离线边界 / R4 意图共享登记口径 | `VoiceInputService.describeAsrError()`：离线模型不可用/无权限/未知错误 → 中文降级提示（「请改用键盘输入」），头注释写明 `online:1` = 系统预置端侧模型、非联网；`InsightShareService` 头注释写明个人开发者不做平台登记、不伪造 `insight_intent.json`、失败静默降级 | `services/VoiceInputService.ets`、`services/InsightShareService.ets` |

### 5.2 鸿蒙 7 P0/P1 特性收口

- 通知渠道：`NotificationPushService.ensureSlots()` 显式 `addSlot(SOCIAL_COMMUNICATION / SERVICE_INFORMATION)`；
- 通知分组：四类通知统一 `groupName: 'whisper_pro_alerts'`；
- 角标：@我 / 待办 / 重要 `badgeNumber: 1`，`EntryAbility.onForeground` 调 `notificationManager.setBadgeNumber(0)` 清角标；
- 批量导入全量挂提醒（R11）：`Index` 按导入前后 id 差集，为本批全部新增 TODO 挂提醒（不再仅最新一条）；
- 完整审计（含未做/边界项）见 `docs/HARMONYOS7-FEATURES-2.3.0.md`。

### 5.3 手表方案映射（GT4 小表盘 5.0.0.88 → Lite Wearable）

| 方案项 | 落地方式 | 状态 |
|---|---|---|
| 代理提醒同步手表 | `ReminderService`（`reminderAgentManager` 日历/闹钟型提醒）已实现；发布后由系统同步到华为手表通知 | 代码已实现（运行 NOT VERIFIED） |
| 系统通知同步 | 通知栏分组/角标推送由系统自动同步到手表，无需表端代码 | 系统能力 |
| 可选 Wear Engine 模板化通知 | 需用户本人在 AGC 申请接入 Wear Engine（设备基础信息 + 消息通知）；本轮不写空壳代码 | 列 `docs/USER-ACTIONS-2.3.0.md` #8 |
| 日历同步 | `CalendarLinkService` 写入系统日历，随华为账号日历同步到手表 | 代码已实现 |
| 明确不做 | 不做手表端应用（GT4 5.0.0.88 属 Lite Wearable，不开放三方 ArkTS HAP/通知读取 API）；不申请 `SUBSCRIBE_NOTIFICATION` | — |

### 5.4 验证证据（2.3.0 收口）

- **BUILD PASS**：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon` → `BUILD SUCCESSFUL in 23 s 809 ms`，exit 0，日志 `_workspace/.workbuddy\build-230-3.log`；
- 未签名调试 HAP：`entry\build\default\outputs\default\entry-default-unsigned.hap`，7,809,084 B，SHA-256 `4BD06B1366633EBD3490F0B58A6B2767377473982FE412CFB701AF5F91605C76`；
- 编译产物 `entry\build\default\intermediates\res\default\module.json`：versionName 2.3.0 / versionCode 2300000；权限 `INTERNET`、`GET_NETWORK_INFO`、`VIBRATE`、`ACCESS_BIOMETRIC`、`MICROPHONE`、`PUBLISH_AGENT_REMINDER`、`READ_CALENDAR`、`WRITE_CALENDAR`；metadata `ohos.arkui.UIMaterial.state=enable`、`client_id=PLACEHOLDER_HUAWEI_CLIENT_ID`；
- **自测 PASS**：`node scripts/selftest/run-message-split-test.mjs` → `PASS 44 assertions` / `ALL ASSERTIONS PASSED`，exit 0，日志 `_workspace/.workbuddy\selftest-split-230.log`；
- **RUNTIME NOT VERIFIED**：`hdc list targets` → `[Empty]`，无模拟器/真机进程（2026-12-18 重试）；所有运行期效果未实测。

### 5.5 剩余边界（不阻塞收口）

- `client_id` 仍为占位值；AGC 应用创建、SHA-256 指纹、替换 Client ID、真机授权测试见 `docs/USER-ACTIONS-2.3.0.md`；
- R12（卡片 text3 对比度 4.25:1）、无障碍逐页 `accessibilityText`、负一屏/锁屏卡片、App Linking 属 P1 遗留/待配置项，见 `docs/HARMONYOS7-FEATURES-2.3.0.md` §三；
- 2.2.0 分支 `feat/v2.2.0-optimization` 保持 `abdd947` 不变；2.3.0 收口另建 `release/2.3.0` 分支并 fast-forward `main`。