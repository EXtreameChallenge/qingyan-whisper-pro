<div align="center">

# Whisper Pro

**群聊消息智能整理 · HarmonyOS 实验性全功能版。**

不拦截、不打扰，在消息进入应用的那一刻做本地分拣：过滤噪音 → 提炼重点 → 归类待办 → 沉淀情报。

[![HarmonyOS NEXT](https://img.shields.io/badge/HarmonyOS%20NEXT-API%2026-1f6feb?style=flat-square)](https://developer.huawei.com/consumer/cn/)
[![ArkTS](https://img.shields.io/badge/ArkTS-ArkUI-00b4d8?style=flat-square)](https://developer.huawei.com/consumer/cn/arkts/)
[![Stage Model](https://img.shields.io/badge/Stage%20Model-AbilityKit-6a4c93?style=flat-square)](#-目录结构)
[![Version](https://img.shields.io/badge/version-2.3.8%20(2300008)-success?style=flat-square)](#-版本与基线)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue?style=flat-square)](#-许可证)

</div>

---

## 📱 界面速览

<div align="center">

| 首页 · 简报总览 | 事项 · 待办列表 | 洞察 · 统计 |
|:---:|:---:|:---:|
| <img src="screenshots/01-home.jpeg" width="230" /> | <img src="screenshots/02-tasks.jpeg" width="230" /> | <img src="screenshots/03-insights.jpeg" width="230" /> |

| 对话页（基线参考界面） | 桌面服务卡片 |
|:---:|:---:|
| <img src="screenshots/04-assistant.jpeg" width="230" /> | <img src="screenshots/05-widgets.jpeg" width="230" /> |

</div>

> 截图来自基线版本界面，随功能回补迭代会更新。

---

## 📌 项目简介

Whisper Pro 是「群聊通知智能整理」应用的 **Pro 分叉仓**，定位为全功能试验田：所有新功能、优化与试验先在本仓落地验证。

- 应用显示名：**Whisper Pro**（不含"轻言"字样）
- 包名（bundleName）：`com.notification.intelligence.pro`
- 版本线：**2.3.8**（versionCode `2300008`）；2.3.7 基线保留在提交 `10ed4e0`，2.3.6 基线保留在提交 `d566a8b`，2.3.2 基线保留在提交 `304d43d`，2.3.1 基线保留在提交 `bb1ce22`，2.3.0 基线保留在提交 `4a8bb4f`，2.2.0 基线保留在分支 `feat/v2.2.0-optimization`
- 开源仓库：`qingyan-whisper-pro`，组织 **EXtreameChallenge**，同步镜像 GitHub / Gitee / GitCode 三平台
- 数据架构：**本地优先**——通知与情报数据仅存本机；仅「华为账号登录 / 授权 / 撤销授权」经 Account Kit 联网获取账号标识（UnionID），2.3.0 起声明 `INTERNET` + `GET_NETWORK_INFO`；本地离线账号始终作为兜底
- 2.3.7 更新：补齐 C 阶段模拟器运行态缺陷——账号页“登录 / 注册”切换后高亮不随状态刷新（`@Builder` 按值传参导致）；日历「＋ 新建」胶囊底色与森野绿主题不一致；单屏横屏 AI 助理欢迎区压住输入栏（改为可滚动并保留竖屏居中）；三屏事项页头部居中错位（宽屏头部收束到左栏）；三屏待办筛选胶囊被裁切。详见 `docs/CHANGELOG-2.3.7.md`
- 2.3.8 更新：修复「历史流水」只显示今日数据的问题，改为显示全部非 IGNORE 提炼记录（最多 200 条，置顶优先，再按时间倒序），跨天记录时间显示为「月-日 时:分」；空态文案同步改为通用记录提示。详见 `docs/CHANGELOG-2.3.8.md`
- 2.3.6 更新：修复模拟器补测发现的三项运行态缺陷——「我的 → 个性化」切换主题后底部 Dock 选中胶囊仍停留上一套主题色（Index 收到颜色广播立即重读主题调色板）；单屏 1008×2232 待办卡片长元信息溢出裁切、勾选圈固定紫色不跟主题；单屏洞察页两列明细卡标题折行、热力卡标题布局与副标题断行异常。详见 `docs/CHANGELOG-2.3.6.md`
- 2.3.5 更新：可执行任务链路修复（先止血再治本）——提醒幂等并取消旧提醒、去重补 `owner_account_id`、统一发送人解析、时间支持「两」/`HH:mm`/今明晚、地点非贪婪、摘要不再被人名短路、首页 Dock 底部真实占位、解锁弹窗品牌改正；新增 `has_action` 字段与 DB v12 迁移，待办/自动提醒/AI 助理/统计全部按「是否含可执行任务」判断，不再绑死 `category === TODO`。详见 `docs/CHANGELOG-2.3.5.md`
- 2.3.4 更新：**V7 全层级 UI 重做 + P0 基线清理**——8 套 canonical 多彩主题（鸢尾紫 / 海盐蓝 / 薄荷青 / 落日橙 / 樱粉 / 森野绿 / 莓果红 / 星夜靛，4×2 主题墙，旧主题 id 自动迁移）、HarmonyOS Sans 全局字体、哑光纸卡 + 发丝描边与统一字阶、全层级 20 个界面（含平板版式、三级 DangerDialog 统一确认、本地拆解步骤持久化 `TaskStepsStore`）；P0 移出 HiFi 壳与云端 AI 网关，业务回到本地规则与本地存储。详见 `docs/CHANGELOG-2.3.4.md`、`docs/DESIGN-SYSTEM-V7-FULL-COVERAGE.md`
- 2.3.3 更新：前端设计体系收口——修复 `AppButton` 无水平内边距导致的文字贴边；账号页、应用锁密码页、新手引导、应用锁全屏遮罩重做（去掉重复标题/超宽拉伸，宽屏内容收束居中）；「提醒与日历」改为 2×2 等宽操作格；新功能中残留的 Emoji 图标替换为 `SymbolGlyph`。详见 `docs/CHANGELOG-2.3.3.md`
- 2.3.2 更新：模拟器实测收口——应用锁未设密码前置拦截、启动强制解锁实测通过；本地助理文案去掉“大模型”承诺；系统代理提醒额度为 0（错误码 1700002）时给出「加入日历 / 导出 .ics」可执行替代提示。详见 `docs/CHANGELOG-2.3.2.md`
- 2.3.0 更新：华为账号登录（Account Kit `LoginWithHuaweiIDButton` LoginType.ID + 静默/资料获取，UnionID 仅映射本机档案、不建云账号）+ 本地离线账号兜底 + 隐私政策 v1.1；**2.3.0 收口**：修复 2.2.0 审查 5 项（消息收录自动挂提醒 / 完成·删除联动取消提醒与日历 / 账号数据按 `owner_account_id` 行级隔离（DB v11）/ Dock 沉浸材质真实探测+实色兜底 / ASR 离线降级提示与意图共享口径）+ 鸿蒙 7 通知渠道/分组/角标 + 手表方案（代理提醒/通知同步/日历同步，不做表端应用）；详见 `docs/CHANGELOG-2.3.0.md`、`docs/HARMONYOS7-FEATURES-2.3.0.md`、`docs/USER-ACTIONS-2.3.0.md`
- 2.2.0 更新（11 项）：深色中性紫黑重绘 + 6 套主题；本地账号登录/注册；语音输入/朗读/分享（小艺多维度）；一次粘贴多条消息预览拆分；6 步新手引导；提炼防照搬原文；实体解析扩至 12 类；8 种记录消息方式（7 种可用；系统通知自动收录受 HarmonyOS 受限权限约束，界面如实标为未提供；摇一摇已按用户要求移除）；待办提醒/日历/每日闹钟/.ics；Dock 毛玻璃与沉浸光感参数补全。详见 `docs/CHANGELOG-2.2.0.md`

---

## 🧭 双版本战略

本项目与上架版仓库 `qingyan-whisper`（应用名「轻言Whisper」）是同一条产品线的两个分叉，分工如下：

| 版本 | 仓库 | 定位 | 状态与边界 |
|---|---|---|---|
| 上架版 | `qingyan-whisper` | **减法过审版**：按华为上架审核红线裁剪权限与功能 | 已冻结，只接收审核驳回修复；新功能不再进入 |
| Pro 版（本仓） | `qingyan-whisper-pro` | **全功能试验田**：新功能、优化、试验只发生在本仓 | 迭代进行中，功能稳定性与合规性在此验证 |

### 功能下放三道闸

Pro 仓验证过的功能，要下放回上架版，必须依次通过三道闸门，**单向流动，上架版永不回流**：

1. **稳定**：回归测试通过，无已知阻断性缺陷；
2. **合规**：符合华为应用市场上架审核红线（权限、隐私、内容口径）；
3. **资质**：涉及 AI 生成服务等需要经营/服务资质的能力，资质齐备后方可上架。

> 上架版仓库冻结不在本仓讨论范围；本仓的问题与 PR 仅针对 Pro 版。

---

## ✨ 功能清单（按状态分层）

### 一、基线功能（来自上架版 r5 代码，已具备）

| 能力 | 说明 |
|---|---|
| 多通道消息收录 | 通过系统分享 / 圈选文本、粘贴、官方 PasteButton 安全粘贴、语音输入或应用内「记一条」收录消息；按 @我 / 待办事项 / 重要通知等类别归档，闲聊噪音不进主视图。HarmonyOS 的 `SUBSCRIBE_NOTIFICATION` 为仅面向企业穿戴应用的受限权限，普通应用不读取其他应用通知，因此不提供后台自动监听 |
| 本地规则引擎 | `RuleClassifier` 规则分类 + `OnDeviceNlpService` 端侧处理，离线可用，不依赖联网 |
| 待办闭环 | 事项查看、详情、历史流水；待办不再只记在脑子里 |
| 情报洞察 | 会话与成员活跃度、时段分布等统计视图 |
| 桌面服务卡片 | `FormAbility` / widget 卡片，把今日情报钉在桌面 |
| 本地数据库 | sqlite 存储，`DatabaseHelper` 统一收口，`NotificationDao` / `IntelligenceDao` 数据访问层 |
| 本地优先运行 | 数据仅存本机；2.3.0 起仅华为账号登录/授权联网（`INTERNET` + `GET_NETWORK_INFO`），网络不可用时回退本地账号 |

### 二、第一批回补（代码完成 · 构建通过 · 模拟器主链路通过，真机 NOT VERIFIED）

以下功能从下架/裁剪状态回补到 Pro 仓，代码与接线已完成，并在 2.3.3 / V7 模拟器验收中跑通主链路；**真机与完整主题/屏幕矩阵仍未验证（NOT VERIFIED）**：

| 功能 | 代码 / 构建 | 运行时 |
|---|---|---|
| 应用锁 / 生物识别 | 代码完成 + 构建通过 | 模拟器密码解锁、错误次数、遮罩与清除确认通过；真机与生物识别硬件 NOT VERIFIED |
| ChatPage 对话页 | 代码完成 + 构建通过 | 模拟器本地检索、会话抽屉、清空确认通过；真机 NOT VERIFIED；联网大模型未实现 |

> 2.2.0 调整：摇一摇及 `ohos.permission.ACCELEROMETER` 已按用户要求移除，不再列入功能清单。

### 三、本地助理与第二批规划

| 方向 | 状态与边界 |
|---|---|
| 本地助理 / AI 问答 | ✅ 已提供本地检索与本地规则整理（`ChatPage`：待办 / 情报检索、规则问答，不联网）；模拟器通过，真机 NOT VERIFIED |
| 联网调用大模型 | 📋 规划中；当前版本仅华为账号登录（Account Kit）会联网，网络不可用时回退本地账号 |
| 端侧语义能力增强、平板/PC 布局适配等 | 📋 规划中，优先级以 Issue 与路线图为准 |

> 路线图是方向不是承诺；标注"进行中/规划中"的能力不代表已可用。

---

## 🧱 技术栈

- **平台**：HarmonyOS NEXT（API 26）
- **语言 / UI**：ArkTS / ArkUI，Stage Model（AbilityKit）
- **构建**：DevEco Studio + hvigor 构建体系
- **本地规则引擎**：`RuleClassifier`（端侧分类，离线可用）
- **数据存储**：sqlite（`DatabaseHelper` v12 + DAO 层），业务表按 `owner_account_id` 行级账号隔离（`DataScope`：登录账号 / 未登录 guest；首次账号登录一次性认领旧数据）；v12 起 `intelligence_item` 带 `has_action`，待办与提醒按可执行任务判定
- **服务卡片**：`WidgetCard` / `FormAbility`
- **联网边界**：本地优先；仅华为账号登录/授权/撤销授权声明 `INTERNET` + `GET_NETWORK_INFO`
- **自测**：
  - `node scripts/selftest/run-message-split-test.mjs`（消息拆条，PASS 44）
  - `node scripts/selftest/run-product-consistency-test.mjs`（产品一致性，PASS 31）
  - `node scripts/selftest/run-rule-engine-tests.mjs`（规则引擎，PASS 134）
  - `node scripts/selftest/run-pipeline-e2e-test.mjs`（全链路 E2E，PASS 112）

---

## 🚀 快速开始

### 环境要求

- [DevEco Studio](https://developer.huawei.com/consumer/cn/deveco-studio/)（配套 HarmonyOS NEXT / API 26 SDK）
- ohpm（DevEco Studio 自带）
- 运行/调试：模拟器或已授权的开发者设备

### 构建步骤

1. 克隆仓库（三平台任选其一，组织 `EXtreameChallenge`，仓库 `qingyan-whisper-pro`）：

   ```bash
   git clone https://github.com/EXtreameChallenge/qingyan-whisper-pro.git
   cd qingyan-whisper-pro
   ```

2. 安装依赖：

   ```bash
   ohpm install
   ```

3. 准备签名配置：把脱敏模板 `build-profile.json5.example` 复制为 `build-profile.json5`，填入**你自己机器**的调试签名信息（`build-profile.json5` 与 `sign/` 均已在 `.gitignore` 中，不入库）。最快方式：DevEco Studio 打开工程 → File → Project Structure → Signing Configs → 勾选自动生成签名，IDE 会生成并回写真实文件。

4. 构建：
   - IDE：DevEco Studio 打开工程根目录 → Build → Build Hap(s)；
   - 命令行：`hvigorw assembleHap`。

5. 安装到模拟器 / 开发者设备；首次启动按引导完成初始化。待办提醒/通知栏按钮需要允许本应用发送通知（系统弹窗或 设置 → 通知 → Whisper Pro），应用不会也无法读取其他应用的通知。
6. 待办「提醒我 / 每天 07:30 闹钟」依赖系统代理提醒额度；若返回错误码 `1700002`，说明当前签名/设备未授予代理提醒额度，请改用「加入日历」或「导出 .ics」，两者不依赖该额度。

> 仓库不包含任何发布签名证书、密钥库（`.p12` / `.cer` / `.p7b`）或 Profile。要上架请按华为官方文档在本机生成并自行保管签名材料。

---

## 📂 目录结构

```
qingyan-whisper-pro/
├── AppScope/                         # 应用级配置（bundleName / 版本 / 图标）
├── entry/src/main/
│   ├── ets/
│   │   ├── entryability/             # 入口 Ability
│   │   ├── formability/ + widget/    # 服务卡片
│   │   ├── pages/                    # 页面（首页 / 事项 / 洞察 / 历史 / 我的等）
│   │   ├── services/                 # 监听、摘要、偏好、接续、主题等服务
│   │   ├── ai/                       # 本地规则引擎 RuleClassifier + 提炼服务
│   │   ├── database/                 # DatabaseHelper 与 DAO 层
│   │   ├── models/                   # 数据模型
│   │   ├── components/               # 通用组件
│   │   └── utils/                    # 工具与设置项
│   └── resources/                    # base / dark 资源（图标、颜色、文案、卡片配置）
├── docs/                             # 项目文档（产品定义、规格、设计、路线图）
├── scripts/selftest/                 # Node 断言自测（拆条 / 规则 / 全链路 / 一致性）
├── tools/                            # 本地辅助工具（如 HAP 签名脚本，不含证书）
├── screenshots/                      # README 截图
├── build-profile.json5.example       # 签名配置脱敏模板
├── hvigorfile.ts                     # hvigor 构建配置
└── LICENSE
```

---

## 🔗 与上架版 `qingyan-whisper` 的关系

- 同一产品的双分叉：上架版负责过审上架，Pro 版负责功能试验与迭代；
- 代码单向流动：Pro → 上架版须过"稳定 / 合规 / 资质"三道闸；上架版的修复不反向回流 Pro 仓；
- 本仓基线保留 v1.11.3 开源首发（提交 `6cf11eb`）；当前基线为上架版 r5 代码（提交 `7d1d572`，即 2.0.0 双线提交包同源）；
- 两个仓库的问题、PR 与讨论分别在各自仓库内处理。

---

## 🔐 隐私与数据

- 通知、情报、待办全部存本机数据库，**默认不上传**；
- 2.3.0 起声明 `INTERNET` + `GET_NETWORK_INFO`，仅在华为账号登录 / 授权 / 撤销授权时对接华为账号服务获取 UnionID（可选头像昵称），不建云侧账号、不上传业务数据；`module.json5` 的 `client_id` 为占位值，需在 AGC 替换为真实 Client ID 后方可跑通真实登录；
- 账号数据隔离：本地 SQLite 按 `owner_account_id` 行级隔离（本地账号 / 华为账号映射档案 / 未登录 guest）；退出登录切回 guest、注销账号物理删除该账号名下业务数据，不影响其他账号；
- 联网调用大模型等第二批能力仍未实现，落地前不会发起除华为账号登录外的联网请求；
- 需用户本人完成的 AGC/指纹/Client ID/真机验证事项见 `docs/USER-ACTIONS-2.3.0.md`；
- 仓库不夹带签名口令、密钥、证书、访问令牌、个人隐私数据或本机绝对路径。

---

## 🤝 参与贡献

Issue 与 PR 都欢迎。提交前请确认：未夹带签名材料、访问令牌、个人隐私数据或本机绝对路径；未提交 `build-profile.json5`、`sign/` 及证书/密钥库文件。

## 📄 许可证

以仓根 [LICENSE](./LICENSE) 为准：**Apache License 2.0**。提交贡献即表示同意按 Apache-2.0 发布。
