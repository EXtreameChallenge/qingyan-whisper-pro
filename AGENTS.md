# AGENTS.md — 智能体统一入口文件

> 项目：Whisper Pro（`qingyan-whisper-pro`，组织 EXtreameChallenge，GitHub / Gitee / GitCode 三平台镜像）
> 本文件是所有 AI 智能体接手本项目前的强制阅读入口。

## 一、项目用途与双版本战略

Whisper Pro 是 HarmonyOS 应用「群聊通知智能整理」的 **Pro 分叉仓**，定位为全功能试验田：新功能、优化、试验只在本仓落地。应用显示名 **Whisper Pro**（不含"轻言"字样），包名 `com.notification.intelligence.pro`，版本线 **2.3.0**（versionCode `2300000`）。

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
screenshots/                               # README 截图
build-profile.json5.example                # 签名配置脱敏模板
```

技术栈：HarmonyOS NEXT（API 26）/ ArkTS / ArkUI，Stage Model；本地规则引擎 `RuleClassifier`；sqlite（`DatabaseHelper` v11 / DAO，DB v11 起三张业务表（`notification_item`/`intelligence_item`/`chat_message`）带 `owner_account_id`，`utils/DataScope.ets` 统一 owner，DAO 读写按 owner 过滤）。
自测命令：`node scripts/selftest/run-message-split-test.mjs`（断言 + 退出码，日志写 `.workbuddy/selftest-*.log`）。
2.3.0 收口文档：`docs/PLAN-2.3.0-CLOSURE.md`、`docs/HARMONYOS7-FEATURES-2.3.0.md`、`docs/USER-ACTIONS-2.3.0.md`（需用户本人操作：AGC/指纹/client_id/真机验证）。
数据与联网边界：数据本地优先，业务数据不落云；**2.3.0 起声明 `INTERNET` + `GET_NETWORK_INFO`，仅用于华为账号登录（Account Kit：`LoginWithHuaweiIDButton` LoginType.ID / 静默登录 / profile / 撤销授权）获取 UnionID**；本地离线账号（`AccountService`）始终作为兜底；`module.json5` 的 `client_id` 当前为占位值，需 AGC 真实 Client ID 才能跑通真实登录；华为账号只做本机档案映射（`external_account_mapping`），不建云侧账号体系。个人开发者主体不可用「一键登录 / 手机号 scope」（需企业资质）。

## 三、构建与运行

环境：DevEco Studio（配套 HarmonyOS NEXT / API 26 SDK）、ohpm；运行/调试用模拟器或开发者设备。

1. 安装依赖：`ohpm install`
2. 签名配置：复制 `build-profile.json5.example` → `build-profile.json5`，填入本机自有签名凭据；或在 DevEco Studio → File → Project Structure → Signing Configs 勾选自动生成签名。
3. 构建：
   - IDE：DevEco Studio 打开工程根目录 → Build → Build Hap(s)；
   - 命令行：`hvigorw assembleHap`。
4. 安装到模拟器/开发者设备，首次启动按引导授予通知使用权。

## 四、红线

- **禁止提交签名凭据/密钥/证书**：`build-profile.json5`、`sign/`、`*.p12`、`*.cer`、`*.p7b`、`*.csr`、`*.jks`、`*.keystore`、`local.properties` 均已在 `.gitignore`，不得入库；不得在文档、日志、代码注释中记录凭据或访问令牌。
- **不改 LICENSE**：许可证以仓根 LICENSE 为准（Apache-2.0），不得修改许可证文本与归属。
- **不与上架版仓库互相回流**：代码单向 Pro → 上架版；上架版冻结，其修复不在本仓讨论、不反向合入。
- 不在本仓讨论上架版仓库的冻结事项；跨仓库问题分别在各自仓库处理。
- 未验证的运行结果不得写成"已通过"；无证据事项标注 NOT VERIFIED。

## 五、功能边界

- **第一批回补（进行中）**：应用锁 / 生物识别、ChatPage 对话页（摇一摇及 `ACCELEROMETER` 权限已按用户要求移除）。2.2.0 已交付 11 项优化（`feat/v2.2.0-optimization`）；2.3.0 交付华为账号登录 + 2.2.0 审查 5 项修复 + 鸿蒙 7 通知渠道/分组/角标 + 手表方案映射（见 `docs/CHANGELOG-2.3.0.md`）。
- **第二批规划（尚未开工）**：AI 问答 / 本地助理；**联网调用大模型端点的能力属第二批**，不得在未确认前引入除华为账号登录（Account Kit）之外的联网能力或外部端点调用。
- 文档与代码中标注"进行中 / 规划中"的能力不得描述为已可用。
