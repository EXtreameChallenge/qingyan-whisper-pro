# AGENTS.md — 智能体统一入口文件

> 项目：Whisper Pro（`qingyan-whisper-pro`，组织 EXtreameChallenge，GitHub / Gitee / GitCode 三平台镜像）
> 本文件是所有 AI 智能体接手本项目前的强制阅读入口。

## 一、项目用途与双版本战略

Whisper Pro 是 HarmonyOS 应用「群聊通知智能整理」的 **Pro 分叉仓**，定位为全功能试验田：新功能、优化、试验只在本仓落地。应用显示名 **Whisper Pro**（不含"轻言"字样），包名 `com.notification.intelligence.pro`，版本线 **2.3.8**（versionCode `2300008`；2.3.5 完成 A 止血 + B 可执行任务解耦，2.3.6 修复模拟器补测发现的三项缺陷：主题切换后 Dock 选中色滞后、单屏待办卡片元信息溢出/勾选圈不跟主题、单屏洞察两列明细卡标题折行与热力卡布局异常；2.3.7 补齐运行态缺陷：账号页登录/注册高亮不随状态刷新、日历「＋ 新建」底色不跟主题、单屏横屏 AI 助理压住输入栏、三屏事项头部居中错位、三屏待办筛选胶囊裁切；2.3.8 修复「历史流水」只查今日数据的问题——新增 `getHistory` 查询全部非 IGNORE 记录，跨天记录时间显示为「月-日 时:分」）。

产品线另有上架版仓库 `qingyan-whisper`（应用名「轻言Whisper」），是减法过审版，**已冻结**，只接收审核驳回修复。功能下放路径为 **Pro → 上架版，单向流动，上架版永不回流**；下放须过三道闸：稳定（回归通过）/ 合规（华为上架审核红线）/ 资质（如 AI 生成服务资质）。

- 基线：git 历史保留 v1.11.3 开源首发（`6cf11eb`）；当前基线为上架版 r5 代码（`7d1d572`，2.0.0 双线提交包同源）。

## 二、目录结构要点

```
AppScope/                                  # 应用级配置（bundleName / 版本 / 图标）
entry/src/main/
├── ets/
│   ├── entryability/                      # 入口 Ability
│   ├── formability/ + widget/             # 服务卡片（FormAbility）
│   ├── pages/                             # 页面
│   ├── services/                          # 监听、摘要、偏好、接续、主题等服务
│   ├── ai/                                # 本地规则引擎 RuleClassifier + 提炼服务
│   ├── database/                          # DatabaseHelper 与 DAO 层（sqlite）
│   ├── models/                            # 数据模型
│   ├── components/                        # 通用组件
│   └── utils/                             # 工具与设置项
└── resources/                             # base / dark 资源
docs/                                      # 产品定义、规格、设计、路线图
screenshots/                              # README 截图（仓库内已跟踪）
_workspace/                               # 本地辅助资产区（设计源工程/历史交付/报告/数据；Git 忽略，不入库）
build-profile.json5.example                # 签名配置脱敏模板
```

技术栈：HarmonyOS NEXT（API 26）/ ArkTS / ArkUI，Stage Model；本地规则引擎 `RuleClassifier`；sqlite（`DatabaseHelper` v12 / DAO，DB v11 起三张业务表带 `owner_account_id` 行级隔离；DB v12 起 `intelligence_item` 带 `has_action`，待办/提醒/AI 助理统一按可执行任务判断，不再绑定 `category === 'TODO'`）。
自测命令：`node scripts/selftest/run-message-split-test.mjs`（基线 PASS 44）、`node scripts/selftest/run-product-consistency-test.mjs`（基线 PASS 31）、`node scripts/selftest/run-rule-engine-tests.mjs`（2.3.6 基线 PASS 134）、`node scripts/selftest/run-pipeline-e2e-test.mjs`（2.3.6 全链路基线 PASS 112）；脚本输出到 stdout，历史重定向日志在 `_workspace/.workbuddy/selftest-*.log`。
2.3.0 收口文档：`docs/PLAN-2.3.0-CLOSURE.md`、`docs/HARMONYOS7-FEATURES-2.3.0.md`、`docs/USER-ACTIONS-2.3.0.md`（需用户本人操作：AGC/指纹/client_id/真机验证）。
数据与联网边界：数据本地优先，业务数据不落云；**2.3.0 起声明 `INTERNET` + `GET_NETWORK_INFO`，仅用于华为账号登录（Account Kit：`LoginWithHuaweiIDButton` LoginType.ID / 静默登录 / profile / 撤销授权）获取 UnionID**；本地离线账号（`AccountService`）始终作为兜底；`module.json5` 的 `client_id` 当前为占位值，需 AGC 真实 Client ID 才能跑通真实登录；华为账号只做本机档案映射（`external_account_mapping`），不建云侧账号体系。个人开发者主体不可用「一键登录 / 手机号 scope」（需企业资质）。

## 三、构建与运行

环境：DevEco Studio（配套 HarmonyOS NEXT / API 26 SDK）、ohpm；运行/调试用模拟器或开发者设备。

1. 安装依赖：`ohpm install`
2. 签名配置：复制 `build-profile.json5.example` → `build-profile.json5`，填入本机自有签名凭据；或在 DevEco Studio → File → Project Structure → Signing Configs 勾选自动生成签名。
3. 构建：
   - IDE：DevEco Studio 打开工程根目录 → Build → Build Hap(s)；
   - 命令行：`hvigorw assembleHap`（`hvigorw` 位于 DevEco 安装目录 `tools/hvigor/bin/`，需设 `DEVECO_SDK_HOME=C:\Program Files\Huawei\DevEco Studio\sdk`）；
   - 本机签名环境已知项：本地 `build-profile.json5` 明文口令会触发 hvigor 末步 `SignHap` 报 `00303117`（`CompileArkTS` / `PackageHap` 可完成，hvigor 整体仍返回 `BUILD FAILED`）；此时用 `python tools/sign_hap.py <unsigned.hap> <out.hap>` 签名，汇报须区分编译打包与 hvigor 自动签名，不得写成整体 BUILD SUCCESSFUL。
4. 安装到模拟器/开发者设备，首次启动按引导授予通知使用权。

## 四、红线

- **禁止提交签名凭据/密钥/证书**：`build-profile.json5`、`sign/`、`*.p12`、`*.cer`、`*.p7b`、`*.csr`、`*.jks`、`*.keystore`、`local.properties` 均已在 `.gitignore`，不得入库；不得在文档、日志、代码注释中记录凭据或访问令牌。
- **`_workspace/` 与云端剥离归档禁止入库**：`_workspace/` 含历史签名 HAP、含证书/口令备份的 zip（`.agent-collaboration/backups/`）和本地数据库，已由 `.gitignore` 的 `/_workspace/` 忽略；不得取消忽略或提交。`HANDOFF.md` 含本机路径与私有验收路径，已由 `.gitignore` 忽略，只留本地交接。已从主仓剥离的云端网关与 HiFi 壳源码归档在 `_workspace/.agent-collaboration/backups/removed-20261226-hifi-cloud/`，未经用户重新授权不得搬回源码树或恢复外部端点调用。
- **不改 LICENSE**：许可证以仓根 LICENSE 为准（Apache-2.0），不得修改许可证文本与归属。
- **不与上架版仓库互相回流**：代码单向 Pro → 上架版；上架版冻结，其修复不在本仓讨论、不反向合入。
- 不在本仓讨论上架版仓库的冻结事项；跨仓库问题分别在各自仓库处理。
- 未验证的运行结果不得写成"已通过"；无证据事项标注 NOT VERIFIED。

## 五、功能边界

- **第一批回补（进行中）**：应用锁 / 生物识别、ChatPage 对话页（摇一摇及 `ACCELEROMETER` 权限已按用户要求移除）。2.2.0 已交付 11 项优化（`feat/v2.2.0-optimization`）；2.3.0 交付华为账号登录 + 2.2.0 审查 5 项修复 + 鸿蒙 7 通知渠道/分组/角标 + 手表方案映射（见 `docs/CHANGELOG-2.3.0.md`）。
- **第二批规划（尚未开工）**：AI 问答 / 本地助理；**联网调用大模型端点的能力属第二批**，不得在未确认前引入除华为账号登录（Account Kit）之外的联网能力或外部端点调用。
- 文档与代码中标注"进行中 / 规划中"的能力不得描述为已可用。

## 六、当前设计落地与交接（2026-12-30 实况）

- **工作区真实进度（2026-12-30 收口）**：`AppScope/app.json5` 为 **2.3.8**（versionCode `2300008`）；当前分支 `feat/huawei-account-login`，本地提交链 `bdb1a1c` 2.3.5 → `71fb0e5` 文档路径 → `79c0f6f` 设计/文档归档 → `30fad71` 忽略规则 → `bf95215` V7/P0 累计源码 → `ea9c216` 签名工具 → `71ed46b` 文档状态 → `d566a8b` 2.3.6 运行态缺陷修复 → `74ab44e` 2.3.6 文档状态 → `9787694` 2.3.7 运行态缺陷修复 → `bf4051c` 2.3.7 文档状态 → `10ed4e0` D 阶段推送结果 → 2.3.8 历史流水修复与文档（当前 HEAD）；`main` 与 `feat/huawei-account-login` 已同步推送至 GitHub / GitCode / Gitee 三平台。分批执行记录见 `_workspace/.agent-collaboration/handoffs/2026-12-29-commit-split-plan.md`；`HANDOFF.md` 已由 `.gitignore` 忽略，只留本地。
- **P0 基线清理（用户 2026-12-27 拍板并已执行）**：①移出 HiFi 壳、在主仓真壳上用原生组件 + Service/DAO 真数据落地 V7；②剥离云端 AI 网关与外部端点（`server/` 后端、`CloudGatewayService`、`GatewayDefaults`、`scripts/hifi`、`tools/hifi`、HiFi 屏壳等已移出主源码树，备份在 `_workspace/.agent-collaboration/backups/removed-20261226-hifi-cloud/`）。记录见 `_workspace/.agent-collaboration/reports/pro-v7-p0-baseline-cleanup.md`。
- **V6.1 四项决策已确认**：用户于 2026-12-27 拍板全部按推荐方案执行（记录见 `_workspace/.agent-collaboration/handoffs/2026-12-27-mainrepo-b0b4-task-brief.md` §7），不再是待确认项。
- **V7 B0→B4 已落地到 ArkUI 工作区**：令牌/8 主题/字体/Dock 取色、分段收敛与三态、二级页、三级浮层 `DangerDialog`、本地拆解步骤持久化（`TaskStepsStore`）等已写入 `entry/src/main/ets/`。总结报告：`_workspace/.agent-collaboration/reports/pro-v7-b4-summary.md`。
- **已验证证据（截至 12-30 记录）**：自测记录 PASS 44 + PASS 31 + PASS 134 + PASS 112（2.3.8 构建前重跑，rc=0）；`CompileArkTS`/`PackageHap`/`PackingCheck` 通过（2.3.8 构建因页面文件不足 1455 失败一次，设 `JAVA_TOOL_OPTIONS='-XX:InitialHeapSize=134217728 -Xmx268435456'` 后通过；hvigor `SignHap` 仍受本机 `00303117` 影响失败，用 `tools/sign_hap.py` 签名）；最新签名包 `_workspace/dist/WhisperPro-2.3.8-signed.hap`（8,056,120 B，SHA-256 `042C7192C2EC7DC87F31745CE2A30030ECEEA91504F51D401F18A4FEDF52C235`）；三折叠模拟器（`127.0.0.1:5555`）安装 `install bundle successfully`，`bm dump` 核对 `versionCode 2300008 / versionName "2.3.8"`；2.3.8 单屏竖屏解锁后「事项 → 历史流水」实拍显示跨天记录，滚动底部「已显示 8 / 8 条」（`e-2.3.8/history_238.jpeg`、`history_238_bottom.jpeg`、`history_238.json`、`history_238_bottom.json`）；E 阶段日历新建日程 `CalendarE2E` 保存后 12 月 30 日日程由 1 项变 2 项、`09:00` 落库（`intelligence_item.id=8`、`category=TODO`、`has_action=1`、`due_time=2026-12-30T09:00`、`app_name=日历`、`owner=guest`），升级 2.3.8 后数据库仍有 8 条且 id=8 保留（`e-2.3.8/after_save.jpeg`、`cal_check.db*`、`cal_check238.db*`）；2.3.7 既有验证保留：单屏竖屏应用锁（`c-2.3.6-matrix/final237_launch.jpeg`）、单屏横屏 AI 助理（`final237_landscape_chat.jpeg`）、恢复单屏（`final237_restored_single.jpeg`）、同源 cfix2 账号全流程与三屏实拍（`c-2.3.6-states/`、`c-2.3.6-matrix/fix3_*`）。
- **未验证（NOT VERIFIED，禁止写成已通过）**：真机运行（2026-12-30 `hdc list targets` 仅 `127.0.0.1:5555` 模拟器，无物理设备接入；应用锁/通知监听/待办提醒/2.3.8 修复项均未真机复测）；华为账号真实 AGC Client ID 登录；双屏折叠态 / 平板竖屏 / 矮窗；InsightDetail / History / Calendar 错误态；其余 6 套主题与深色档矩阵；History 200 条上限外数据与跨年记录年份展示；Calendar 新建日程跳详情页与系统日历提醒授权/触发链路；2.3.8 仅单屏竖屏复测历史流水，其它形态未重拍；Calendar 新建弹层顶部栏未盖遮罩、Dock 浮在遮罩上的观感待定。
- **设计稿与源工程入口**：主文档 `docs/DESIGN-SYSTEM-V7-FULL-COVERAGE.md`；看板 `docs/design/ui-v7-board.html`；V7 源工程/QA/45 张评审截图在 `_workspace/.workbuddy/design_v7/`（正式截图用 `qa/shoot_final.mjs`；`shoot.py` 是 V6 旧脚本）。高保真草稿 ArkUI 工程（v62 定稿冻结，作只读素材库/对照尺）在 `_workspace/.dumate/arkui_v7_hifi/`。
- **目录与数据位置（2026-12-29 合并）**：原同级 `QingyanWhisperPro_WORK_20261211_aux` 已合并回主仓，非源码资产统一在 `_workspace/`（映射说明见 `_workspace/README.md`）；README 5 张图已回到 `screenshots/`。旧构建缓存（`entry_build`/`hvigor_cache`/`cache`）与已校验 SHA-256 的 1.16 GB `v62` 快照 zip 移至仓外归档 `D:\Project\_archive\QingyanWhisperPro_aux_retired_20261229\`（未删除）。原云端网关数据库快照在 `_workspace/server/data/whisper-gateway.db`（已合并 WAL；原始三件套在同级 `pre-checkpoint-original/`）。
- **2.3.5 A+B 已落地（2026-12-29，见 `docs/CHANGELOG-2.3.5.md`）**：A 止血（ReminderService 幂等取消旧提醒、NotificationDao 去重补 owner、MessageSplitter/NotificationListenerService 统一发送人解析含空格昵称与时间冒号排除、时间补「两」/`HH:mm`/今明晚、地点非贪婪、摘要人名不短路、首页 List 底部 Dock 真实占位、AppLock 解锁标题改 Whisper Pro）；B 治本（`has_action` 字段 + DB v11→v12 迁移回填旧 TODO、`detectActionableTask` 独立判定、`AIExtractService` 对所有非 IGNORE 抽时间/行动项、SmartRefiner 标题重写支持动宾语序、待办列表/自动提醒/AI 助理/统计/服务卡片全按 `has_action`）。验证：`run-rule-engine-tests.mjs` PASS 134、`run-pipeline-e2e-test.mjs` PASS 112、拆条 44、一致性（工作区含 V7 测试扩展）31 / 2.3.5 提交快照 22；`CompileArkTS`+`PackageHap` 通过，hvigor 整体仍因本机 `SignHap 00303117` 为 BUILD FAILED；无设备连接，运行态实拍与真机提醒 **NOT VERIFIED**。
- **下一步与 Git 纪律**：D 阶段三平台推送与 2.3.8 历史流水修复已完成（2026-12-30，三平台远端为当前分支 HEAD）；下一步需接入真机（EBG-AN00）并配置真实 AGC Client ID 后补真机验收与通知/提醒链路，再补双屏/平板竖屏/矮窗与深色主题矩阵；GitHub 直连 `github.com` 仍会超时/重置，推送可继续用本机临时隧道到可用 GitHub IP；**严禁提交 `_workspace`、`HANDOFF.md` 或任何签名凭据**。
