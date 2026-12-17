# Whisper Pro 2.3.0 更新记录（华为账号登录 · Account Kit）

- 版本：2.2.0（2200000）→ **2.3.0（2300000）**
- 分支：`feat/huawei-account-login`（自 `feat/v2.2.0-optimization` 提交 `abdd947` 切出；2.2.0 分支与 `main` 均未改动）
- 研究依据：`.workbuddy\research-1217c\R7-huawei-account-kit.md`（35 条官方链接逐条标注核实状态）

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

- **BUILD PASS**：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`，日志 `.workbuddy\build-230-1.log`，BUILD SUCCESSFUL in 31 s 729 ms；未签名调试 HAP `entry\build\default\outputs\default\entry-default-unsigned.hap` 7,769,712 B，SHA-256 `D629C8BA2EDB3CB4B0B0D73D14E4AE7E2F18A893FF4EE095D911AE9CA8EE95C5`；
- 编译后 `module.json` 已核对含 `client_id`、`ohos.permission.INTERNET`、`ohos.permission.GET_NETWORK_INFO`；
- **RUNTIME PASS：NOT VERIFIED**（无真机/模拟器；未做按钮拉起、UnionID 返回、退出/注销链路实测）。

## 四、已知边界与未核实项

- `client_id` 为占位值：必须在 AGC（HarmonyOS 开发者中心）创建同包名 `com.notification.intelligence.pro` 应用、配置 SHA-256 证书指纹（调试/发布分别配置）并替换 `client_id`，真实登录才可能成功；
- **ID 登录是否必须显式声明 INTERNET / GET_NETWORK_INFO**：官方 ID 登录指南未列权限条目，本版按流程联网（错误码 1001502005）推断声明，需真机断网实测确认；
- **未上架包能否跑通真实授权**、Account Kit 是否收费、ArkTS 是否有独立 signOut、纯客户端读取 UnionID 是否触发 APP 备案：均未核实；
- 个人开发者**不可用**「一键登录（手机号 + UnionID）」与 `phone` scope（需企业开发者）；`email` scope 未核实；
- 纯客户端读 unionID 安全强度弱于官方推荐「Authorization Code → 服务端换 Token」链路，已在代码注释披露；
- 2.2.0 遗留风险（通知监听自动收录未挂提醒、完成/删除未联动取消提醒、账号未做数据隔离等）本版未处理。