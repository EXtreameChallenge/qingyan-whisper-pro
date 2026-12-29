# 轻言 Whisper Pro · 设计系统 V6.1「把 V6 落到 HarmonyOS 7」

> 状态：**可落地性审查 + 原生实现规范修订**（2026-12-25）｜本文件不修改 ArkUI 业务代码。
> 基线：项目 `compileSdk / targetSdk / compatibleSdk = 26.0.0`（HarmonyOS 7 / API 26），`deviceTypes = phone + tablet`，已开启 `ohos.arkui.UIMaterial.state = enable`。
> 上游：`docs/DESIGN-SYSTEM-V6.md`、`docs/design/ui-v6-board.html`。视觉方向沿用 V6；本文件只回答三件事：**哪些能直接做、哪些必须换原生实现、哪些后端/服务还不存在**。

---

## 0. 结论

**V6 的美术方向可以保留，但不能按网页稿 1:1 搬到 ArkUI。**

按本文件修订为 V6.1 后，手机/平板的主体设计都能在现有 ArkUI（API 26）落地，不需要引入第三方 UI 库，也不需要恢复联网大模型；但 V6 里有 **5 处「画出来了、后端还没有」** 的内容，必须改口径或补服务，不能假装已有：

1. 待办详情「执行清单 1/3 已完成」→ 没有 checklist 数据模型，也没有持久化进度；
2. 待办详情「备注与附件」→ 没有备注字段、没有附件解析/附件表；
3. 洞察「高频事项」彩色 chip → 没有主题/关键词聚合服务，当前模型没有 topic 字段；
4. AI 助理「查看原文 / 本次引用 3 条」→ 当前检索结果只有 `text + score`，没有条目 id、来源、时间；`ChatMsg` 也不保存引用；
5. 我的「每日简报 · 每早 08:00 · 开关」→ `generateDailyBrief()` 和 `pushDailyBrief()` 两个零件存在，但**没有任何调用点、定时调度和设置项**。

另外 3 个必须修的现有实现问题：

- Dock 的沉浸光感 `materialColor` 写死了旧紫色 `#1A6D28A6 / #26C99BE8`，换主题后玻璃底色仍偏紫；**只允许改颜色，不改 Dock 结构/尺寸/动效**。
- 现有 AI 问答的操作 chip 有 9vp 字号、约 15–24vp 高，低于 HarmonyOS「点击热区 ≥ 40vp × 40vp」的 UX 建议；V6 不能继续沿用这套尺寸。
- 现有按钮/用户气泡常见「白字 + `themeAccent`」。浅色档 sunset 白字对比度 3.78、mint 3.87，均低于 4.5；深色档 accent 是提亮色，白字更低。需要 `onAccent / actionBg` 令牌，不能写死 `Color.White`。

---

## 1. 调研结论：只取能用于验收的部分

### 1.1 UI Notes：它给的是「上线产品长什么样」的验收标准

UI Notes（`https://uinotes.com/`）的定位是「真实产品 UI 设计灵感库」：496 个应用、185,606 张截图，只收已上线产品的完整截图与版本，不收飞机稿。它对本次设计的约束不是某种配色，而是四条「真实产品感」规则：

1. **信息密度先于装饰**：真实 App 的主体是列表行、分区标题和系统控件，不是每屏一块海报。V6 的「大日期封面 / 琥珀结论 / 主色封面」保留，但每屏只能有 **1 个主色面 + 最多 1 个暖色强调面**，其余回到哑光纸卡与列表。
2. **颜色更多来自主题和小面积状态，不来自满屏彩卡**：中性面占 ~85–90%，主色 ~10%，第二束光/分类色 ~5%；分类色只用于小 chip、序号、状态点、图表柱，不做整张卡片的底色。
3. **必须画真实状态**：空态、加载、错误、长文本、禁用、深色、大字体。V6 看板目前只有「有数据 / 空态」两种，进入实现前要把加载/错误/长文本策略写清。
4. **原生控件优先**：导航、弹窗、开关、菜单、输入框使用系统/标准 ArkUI 控件，只做令牌级定制；不为了像网页稿而重建一套控件。

### 1.2 HarmonyOS 7 官方要求（决定实现方式）

| 主题 | 官方要求 / 能力 | 对 V6.1 的约束 |
|---|---|---|
| 色彩 | 色彩分层：背景→容器→强调；品牌色作为特征强调，不大面积铺；满足对比度 | 8 主题只换 `accent/soft/deep/gradient` 与中性色调；语义色固定；按钮用 `actionBg/onAction` |
| 字体排印 | 默认鸿蒙黑体；自定义字体仅用于品牌/沉浸表达；最小可读字号、一致字体风格、简洁层级、支持系统大字体 | UI 全部 HarmonyOS Sans；思源宋体只用于每屏最多 1 处引语；禁止网页 Inter / Noto Sans SC；正文 14vp，说明 12vp，功能标签 ≥12vp |
| 应用 UX 体验建议 | 所有界面响应系统返回；全屏界面有返回/关闭；支持多屏；挖孔区适配；**点击热区不得小于 40vp × 40vp**；满足最小字号与色彩对比度 | 所有 chip/圆按钮/文字链用 `.responseRegion` 或 minHeight ≥40vp；主操作 48vp；不再出现 9vp 可点击标签 |
| 沉浸光感（API 26） | `uiMaterial.ImmersiveMaterial`；开启 `UIMaterial.state=enable` 后，普通组件仅在 Navigation/NavDestination 标题栏、`Tabs` 且 `barPosition.End` 的底部栏，以及 Toggle/Slider/Select/弹窗/菜单/Toast 等系统组件自动生效；材质随深浅色与算力自适应，是稀缺 GPU 资源 | 只让 **Dock（现有）、标题栏（如后续用 Navigation/HDS）、弹窗/Toggle** 使用系统材质；V6 中 48 处 `backdrop-filter` 的玻璃卡片全部降级为哑光纸卡/渐变卡；**不改 Dock** |
| 响应式 | 横向断点 sm [320,600)、md [600,840)、lg [840,1440)、xl ≥1440；同时看纵向断点/高宽比；断点面向窗口而非设备 | 用宽度 + 高度双重守卫；`<840` 不套平板布局；`840–1039` 只做两栏；三栏只在 `≥1040` 且 `height≥540`；平板竖屏 736×1120 落 md，用单栏 + 现有 Dock |
| 平板 | 支持横竖屏/分屏/自由窗；效率类应用用分栏布局；官方推荐 `HdsTabs` 悬浮 + miniBar、`HdsNavigation` 渐变模糊标题栏 | 现有 88px 左侧 `WideNavigationRail` 保留（冻结）；`@kit.UIDesignKit` 在本机 SDK 中存在，但**本轮不把 Dock 迁到 HdsTabs**：现有标准 `Tabs` 已经实装官方 `barFloatingStyle + systemMaterial`，迁移会破坏 Dock 冻结基线 |

官方参考：
- 设计中心：https://developer.huawei.com/consumer/cn/design
- 沉浸光感开发指导：https://developer.huawei.com/consumer/cn/doc/HarmonyOS-guides/arkts-immersive-light-sense-overview/
- 沉浸光感最佳实践：https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-spatiality-immersive
- 应用 UX 体验建议：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/experience-suggestions-ux
- 文本排版：https://developer.huawei.com/consumer/cn/doc/design-guides/typography-0000002622688363/
- 色彩设计：https://developer.huawei.com/consumer/cn/doc/design-guides/color-0000001776857164/
- 响应式布局：https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-multi-device-responsive-layout
- 平板应用开发：https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-pad-guide
- HdsTabs API：https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ui-design-hdstabs

---

## 2. 项目实测基线（本地源码核查，2026-12-25）

| 项目 | 实际情况 | 对 V6.1 的意义 |
|---|---|---|
| SDK / 设备 | `build-profile.json5`：`compatible/compile/targetSdkVersion` 均 `26.0.0`；`module.json5`：`deviceTypes` 含 phone、tablet，`ohos.arkui.UIMaterial.state = enable` | HarmonyOS 7 特性可用；只需围绕 API 26 写原生 UI |
| Dock | `Index.ets` 已用 `Tabs` + `barOverlap(true)` + `barFloatingStyle(... systemMaterial: uiMaterial.ImmersiveMaterial(...))`，含三段探测与实色兜底 | **不要重写**；V6.1 只修 `materialColor` 硬编码旧紫 |
| 主题系统 | `Themes.ALL` 现有 6 套，全部是紫色系（hearthly / lavender / grape / sakura / mist / clay）；`ThemeService` 用 `SCHEMA_VER = 6`，未知 id 回落默认 | 8 套多色主题可行：扩 `Themes.ALL` + 迁移映射 + 对比度令牌；`accent` 已被 15 个页面使用，改动面可控 |
| 字体 | `entry/src/main/resources/rawfile/SourceHanSerifCN-Regular.otf` + `OFL-LICENSE.txt` 已随包；但现状是 `EntryAbility.applyGlobalFont()` 把全局默认字体设成 `SourceHanSerifCN`，`Typography.FAMILY` 也指向衬线 | 思源宋体可离线用，但 V6.1 必须把**全局默认改回 HarmonyOS Sans**，宋体只通过显式 `EditorialFamily` 用在引语；无需新字体，网页字体 Inter / Noto 不带入 |
| 图标 | 现有 ArkUI 全部使用 `SymbolGlyph($r('sys.symbol.*'))` | V6 的 Phosphor 图标只做占位，实现时逐一映射到系统符号；缺的用单色 SVG 资源补齐 |
| AI 助手 | `ApiClientService` 已整体剥离联网：`analyzeMessages` 恒空数组、`chatComplete` 恒未配置、`chatCompleteStream` 直接回调错误；ChatPage 最终走本地检索 + 本地规则整理 | V6「只在本机群消息里找答案，不联网、不上传」**口径属实**；但「大模型生成」分支不可达，文案统一为「本地检索 / 本地规则整理」 |
| AI 检索 | `RetrievedItem { text, score }`，命中项无 id / 来源 / 时间；`ChatRecord` 只存 role/content/timestamp；`loadCorpus()` 的原始通知只取最近 100 条 | 「查看原文」「本次引用」「128 条 / 4 群 / 最近同步」需要扩展检索结构与 DAO 聚合，不能直接用现有字段画 |
| 待办 | `IntelligenceItem` 有 summary/actionItem/dueTime/location/person/priority/isCompleted/groupName/sender/notificationId/entities 等；`TodoDetail` 已有来源元信息、原文溯源、本地规则拆解 3 步、逐条加入待办、提醒/日历 | 封面、分组、详情大部分可派生；**没有 checklist 表、附件、备注**；现有「拆解」是 3 条瞬时建议，不是进度清单 |
| 洞察 | 已有 30 天热力图、早/午/晚三段计数、来源（群聊/私聊/系统）、优先级、完成率、连续活跃、`generateInsight()` 本地规则结论 | 24h 声纹只需从 `timestamp` 增加 24 个小时桶（纯前端聚合，无 schema）；结论卡使用真实 `insightText` 与「本地规则」标记；**没有主题/关键词聚合** |
| 每日简报 | `AIExtractService.generateDailyBrief()` 与 `NotificationPushService.pushDailyBrief(content)` 存在；全仓无调用点、无 08:00 定时、无开关设置 | 目前是「有零件、没接线」。要上线 08:00 简报必须补设置项、调度/触发、幂等去重、通知权限与实测；未接前不得在 UI 放可操作开关 |
| 静态资源 | 页面主色已基本走 `getThemeAccent()/themeAccent`，但 `AppButton / PosterHeader / SplitPane / WideNavigationRail / CalendarPage / ItemsPage / Index` 仍有旧紫色字面量；`WidgetCard`、`LiveViewService` 里固定品牌紫 | V6.1 覆盖 5 个主 Tab + 共用组件；桌面卡片与实况窗作为品牌资产保留固定品牌紫，不在本轮主题联动范围 |

---

## 3. V6 → V6.1 逐项审查（能不能做、后端有没有）

图例：✅ 现有能力可直接做｜🔧 需重写为 ArkUI 原生实现｜🟡 需补 DAO/服务（不改表）｜🟠 需扩模型/迁移（先确认）｜❌ 本轮删改。

| V6 设计点 | 裁决 | ArkUI 实现 | 真实后端 / 处理 |
|---|---|---|---|
| 8 套多色主题、品牌紫默认 | ✅ | 扩 `Themes.ALL`（8 套）；`ThemeService` 升 `SCHEMA_VER=7` 做旧 id 迁移；所有页面用 `tone` 令牌 | 无数据库变更；`ThemeService` preferences 现成 |
| 主题墙（我的） | ✅ | 复用现有 `ProfilePage` 主题选择，改 2×4/4×2 网格；色块 minHeight 48vp | 无 |
| 琥珀第二束光 / 主色大色块 | 🔧 | `linearGradient` + 预计算色值；不用 CSS `color-mix` | 无 |
| 三材质（光面/玻璃/纸） | 🔧 | 光面=linearGradient；纸=纯色/微渐变+hairline+轻阴影；**玻璃只保留 Dock/标题栏/系统弹层**；V6 的 48 处 `backdrop-filter` 卡片玻璃不搬 | 无 |
| 大日期封面（25 / FRI、N 件事·M 件逾期） | ✅ | 本地 Date 计算；规则：逾期优先 → priority 高 → dueTime 近 → 创建时间新；空态封面真实显示 0 件事 | `IntelligenceItem` TODO 列表即可；不编造数据 |
| 7 日玻璃周条 | ✅ | Row/Grid 7 列，真实按 `dueTime` 桶计数；柱子不可点击 | 复用现有截止时间解析；解析失败的条目不计入周条并保留在列表 |
| 待办编辑式分组（逾期/今天/已完成） | ✅ | 现有 `TodoPage` 数据重排；逾期红左条 + 实心「逾期 N 天」；今天琥珀；已完成收进可折叠区 | `dueTime / isCompleted / priority` 已有 |
| 待办详情「执行清单 1/3」 | ❌ | 删除进度清单；改为现有「拆解建议（3 步）」卡，保留「+ 加入待办」 | 无 checklist 字段；`steps[].added` 只在内存中，不是持久化进度 |
| 待办详情「备注与附件」 | ❌ | 删除；替换为现有「原文溯源」「提醒 / 日历」信息行 | 无备注字段、无附件字段与附件解析 |
| 待办详情截止时间光面横条 | ✅ | 复用 `TodoDetail` 截止时间/逾期状态 + 现有提醒/日历入口 | 已有 `dueTime`、`TodoRemindBar`、日历服务 |
| 待办详情「来源消息」卡（群/人/原文） | ✅ | 复用现有 `sourceCard`，按 V6 纸卡重排；原文折叠展开 | `NotificationItem` 按 `notificationId` 取；已有 |
| 洞察 30 天热力图 / 来源条 / 完成率 / 连续活跃 | ✅ | 现有 `InsightsPage` 数据保留，只重排视觉 | `IntelligenceDao.getAll()` 本地计算 |
| 洞察 24h 三色声纹 + 峰值提示 | ✅ | 新增 24 个小时桶（从 `timestamp` 累计），早/午/晚三色，峰值小时由真实数据取最大；样本为 0 时显示「样本不足」 | 不改表；在 `computeStats` 内加 `hourCounts[24]` |
| 洞察「本周结论」琥珀宋体卡 | 🔧 | 使用真实 `generateInsight()` 文本 + `insightSource`；标签改为「近 30 天结论」（数据口径本来就是最近 30 天）；去掉假 `BRIEF · NO. 052` | 本地规则结果，不显示「大模型生成」；思源宋体已随包 |
| 洞察「高频事项」彩色 chip | 🟡/❌ | V6.1 第一版改为真实可派生的「高频来源」（群聊 Top / 类型 Top / 应用 Top，来自现有 groupName/category/appName）；**高频主题 chip 移到二期** | 当前模型无 topic/keywords；做主题需要新增离线关键词服务 + 阈值 + 缓存，属于新功能 |
| AI 空态主色封面 / 编号问题卡 | ✅ | `ChatPage` 空态重排；编号问题卡点击后填入并调用现有 `send()`；问题要与本地检索/结构化意图匹配 | 现有 3 个快捷问题已验证可走结构化检索 |
| AI 空态「本地消息库 128 条 · 4 个群聊 · 最近同步 12:04」 | 🟡 | 数字必须动态：新增 `countAll() / countDistinctGroups() / getLatestTimestamp()`（或一个聚合方法）；**文案写「已载入 N 条情报 / N 个群聊」并说明口径**；空库显示「还没有消息」 | 当前 `getRecent(100)` 只是最近 100 条，不能冒充全库；不改表，只加 DAO 查询 |
| 助理简报卡（01/02/03、来源） | 🟡 | 将现有 `localAnswer()` 的字符串改为结构化视图模型（要点数组）；视觉按简报卡排；来源固定「本地检索 · 本地规则」 | 需要把回答生成从「拼字符串」改成「返回结构 + 纯文本」；不改表 |
| 助理「查看原文」/ 引用卡 | 🟡/🟠 | 一期：只展示「检索命中 N 条 + 片段列表」，不做跳转、不叫「引用」；二期：`RetrievedItem` 增加 `{kind, id, notificationId, groupName, sender, timestamp}`，`ChatMsg` 增加 `citations[]`，才可「查看原文」与平板右栏「本次引用」 | 一期零 schema；若要历史会话保留引用，需给 chat 表加 `citations` JSON 列并迁移，需确认 |
| 三个圆操作（朗读 / 设待办 / 加日程） | ✅ | 复用 `TtsService`、`actOnAnswer`；圆形热区 ≥44vp，标签 ≥12vp | 已有 |
| 平板三栏会话（左会话 / 中对话 / 右引用） | 🔧 | **三栏只在 `width ≥ 1040 && height ≥ 540`**；`840–1039` 用两栏（会话 + 对话）；`<840` 单栏 + 底部抽屉；右栏一期显示本次检索命中片段 | 不新增后端；避免 840–1000 宽度强行三栏 |
| 平板洞察两栏 / 待办主从 / 我的 1:2 | ✅ | 复用现有 `isWideBp` 与 Profile 1:2 分栏；宽度用 `layoutWeight`，不写死像素列宽 | 无 |
| 我的个人卡统计（N 条情报 / N 项完成 / N 天） | ✅ | `ProfilePage.load` 用现有 DAO 数据计算，空数据归零 | `IntelligenceDao.getAll()`；无需 schema |
| 我的「每日简报 · 08:00」开关 | 🟠 | **未接服务前隐藏整个开关**；如需保留，只做静态说明或手动「生成今日简报」入口；要上线 08:00 必须另立任务补调度、设置项、幂等与通知权限实测 | 零件：`generateDailyBrief()`、`pushDailyBrief()`；缺：调用点、定时触发、开关设置、失败兜底；不是前端改动 |
| Dock | 冻结 | 保持 `Tabs` 现有结构/尺寸/动效/图标布局；**只把 `materialColor` 改为当前主题 accent 的带 alpha 色值**，其余逐字节保持 | `Index.ets` 现有沉浸光感 + 实色兜底；不做 HdsTabs 迁移 |

### 3.1 数据口径必须写死的 6 件事

1. 「已载入 N 条情报」= 当前检索语料去重后的条数（Intelligence 全部 + Notification 最近 100，去重后统计），不是全库；如要全库数字，用新 DAO 统计并标注「共收录」。
2. 「N 个群聊」= `groupName` 非空的去重值；不含私聊/系统。
3. 「最近同步」= 语料中最新 `timestamp`，空库显示「暂无」。
4. 「近 30 天结论」= `generateInsight()` 基于 `InsightStats` 的输出；不写「本周」除非另算 7 天桶。
5. 「高频来源」按真实出现次数降序，样本不足 (<3 条) 时显示「样本较少」。
6. 所有演示型数字（128、12:04、62/38/18/10、BRIEF NO.052、16:00 峰值）**不得写进实现**，只能由数据产生或隐藏。

---

## 4. V6.1 设计标准修订

### 4.1 色彩：8 主题 + 对比度安全令牌

保留 V6 的 8 套多色主题，品牌紫为默认。每套只提供 `accent / accentDeep / accentSoft / surfaceTint / gradient`，中性纸面与文字仍用基础令牌；分类色与语义色固定，不随主题变化。

| id | 名称 | accent | accentDeep | accentSoft | 深色 accent |
|---|---|---|---|---|---|
| violet | 品牌紫（默认） | `#5A3CD6` | `#35208F` | `#F3F2FB` | `#9A80FF` |
| ocean | 海盐蓝 | `#1767E8` | `#0B3E9E` | `#F1F5FC` | `#66A6FF` |
| mint | 薄荷青 | `#0C9188` | `#065C57` | `#EDF7F5` | `#56D4C8` |
| sunset | 落日橙 | `#DD5A22` | `#98360F` | `#FCF3ED` | `#FFA46C` |
| sakura | 樱粉 | `#C93A82` | `#871C52` | `#FBF1F6` | `#F584B9` |
| forest | 森野绿 | `#218153` | `#114E2E` | `#EFF7F2` | `#65C08D` |
| berry | 树莓红 | `#BE2F48` | `#7F1A2C` | `#FBF1F2` | `#F0768A` |
| indigo | 靛蓝 | `#3F4FDB` | `#242D95` | `#F1F2FC` | `#8C97FF` |

旧主题持久化迁移（`ThemeService`，`SCHEMA_VER 6 → 7`）：
`hearthly → violet`、`lavender → indigo`、`grape → violet`、`sakura → sakura`、`mist → ocean`、`clay → sunset`。未匹配 id 仍回落 `violet`。

**新增语义令牌（必须进 `Themes.tone()`，不要在页面现算）：**

- `actionBg` / `onAction`：实心主按钮与用户气泡用。浅色档若 `accent` 对白字 < 4.5 则自动取 `accentDeep` + 白字；深色档统一取 `accent` + 深墨字 `#0C0D13`（不得白字压浅色 accent）。
- `accentText`：浅底上的强调文字/小图标，取 `accentDeep`（全部 ≥ 6.68:1），不直接用浅色 accent。
- `amberSurface / amberInk`：琥珀暖色块固定用深墨字 `#2B1600`（在 `#F3A93B` 上 8.66:1），禁止白字（在白字/`#DD7D19` 上仅 2.99:1）。
- `accentSoft` 只做低饱和底，`accent` 只做大面积光面与装饰大图形；同屏只允许 1 个主色面、最多 1 个琥珀面。

**对比度实测（浅色，2026-12-25 计算）：**

| 主题 | accent / 白 | 结论 |
|---|---:|---|
| violet | 6.88 | 白字可用 |
| ocean | 5.07 | 白字可用 |
| mint | 3.87 | **白字不可用于正文/按钮** → 用 accentDeep 7.85 |
| sunset | 3.78 | **白字不可用** → 用 accentDeep 7.32 |
| sakura | 4.76 | 白字可用 |
| forest | 4.85 | 白字可用 |
| berry | 5.69 | 白字可用 |
| indigo | 6.26 | 白字可用 |

验收线：正文/小标签文字对比度 ≥ 4.5:1；大号展示字与纯图标 ≥ 3:1；深色/浅色两档、8 套主题都要跑一遍脚本，不靠肉眼。

**色彩分布规则（防「太素」也防「花」）：** 主色光面/主按钮 5–10%；琥珀或分类色 5%；其余 85% 是纸面、文字与细线。换主题时只换主色与纸面色相，分类色与语义色不动；整体丰富感来自「主题可切换 + 分区色点/序号/图表」，不是每张卡换颜色。

### 4.2 字体：回到鸿蒙黑体 + 一处宋体

- UI 全部 HarmonyOS Sans；删除网页 Inter / Noto Sans SC 设计依赖。
- **字体迁移（现有代码必须先处理）**：`EntryAbility.applyGlobalFont()` 去掉 `setFont('SourceHanSerifCN')`（改为不覆盖系统默认字体，或显式设 HarmonyOS Sans），只保留 `registerFont` 注册衬线字体；`DesignTokens.Typography.FAMILY` 从衬线改为 `HarmonyOS Sans`，另加 `EDITORIAL_FAMILY = 'SourceHanSerifCN'` 专供引语组件。否则旧页面默认全是宋体，V6.1 的「无衬线功能 UI」不成立。
- `SourceHanSerifCN-Regular.otf` 仅用于每屏最多 1 处引语（洞察结论卡、我的品牌引语），最多 2 行；通过 `EDITORIAL_FAMILY` 显式指定，不用于按钮、数字、正文、标签。
- 字阶（vp/fp，手机；平板保持同阶不放大字号，只增加列宽）：
  - 页面大标题 28–30（与现有 26 对齐可保留 28）
  - 大日期封面 44–48（Light/Medium，算展示数字，不算正文）
  - 区块标题 17–20；卡片标题 15–17
  - 正文 14–16；辅助说明 12–13；功能标签/可点击文字 ≥ 12
  - 眉题/序号可用 11 + 中粗 + 对比度 ≥ 4.5；**不出现 9vp/10vp 的功能文本**
- V6 看板中有 93 处 `<12px` 的字号：进入实现时全部提升到 ≥12（眉题可 11）；由于字号变大，靠删减次要文案和调整间距解决，不压缩行高。
- 数字使用 tabular figures：ArkUI 已确认有 `Text.fontFeature(value: string)`，统计卡/时间/条数加 `fontFeature('"tnum" on')`，避免数字跳动。
- 支持系统大字体：卡片与列表不写死高度；标题 2 行截断，正文允许换行；1.3× 字号不压住 Dock、不裁切按钮。

### 4.3 原生控件 / 材质映射表（写代码照这张表）

| 网页稿手法 | ArkUI 原生做法 | 限制 |
|---|---|---|
| `backdrop-filter` 毛玻璃卡（48 处） | 哑光纸卡：`backgroundColor(bgCard)` + 轻渐变/发丝边框 + `ShadowToken.hearthCard` | 不逐卡做模糊；沉浸光感留给 Dock/标题栏/系统弹层 |
| `color-mix()`（50 处） | 预计算十六进制色（8 位 ARGB 表示 alpha），存进 `Themes.tone()` | 页面内禁止混色逻辑 |
| `linear-gradient`（44 处） | `.linearGradient({ angle, colors })` | 渐变最多 3 个色标；主色面仅限 Hero/封面/主按钮 |
| `text-wrap: balance/pretty`（6 处） | 文案手写断行 + `maxLines` / `TextOverflow.Ellipsis` | 不指望浏览器排版算法；长标题要人工验收 |
| `font-variant-numeric`（23 处） | `Text.fontFeature('"tnum" on')` | 已确认 API 存在 |
| Phosphor 39 个图标 | `SymbolGlyph($r('sys.symbol.*'))`；系统缺失时用单色 SVG `Image` | 不把网页图标字体/SVG 整包照搬 |
| 颗粒噪点 | 复用现有 `rawfile/noise.png`（如已有）低透明度平铺 | 不额外加载大图 |
| 卡片圆角/阴影 | 沿用 token：卡 24 / 内卡 20 / 标签胶囊；阴影只用现有 `ShadowToken` | 禁止局部魔法数字 |
| 按压反馈 | 现有 `clickEffect`/scale 0.96 + `MotionToken`；列表 hover/pressed 用系统态 | 不动效改布局；不新造弹跳动画 |

**热区与系统交互（硬门禁）：**

- 所有可点击元素热区 ≥ 40vp × 40vp；主操作/底部按钮 ≥ 48vp 高；chip 用 `minHeight(40)` 或 `.responseRegion` 扩大，不靠缩小字号腾空间。
- 页面保持系统返回可用；二级页（待办详情、洞察详情、历史会话）保留返回/关闭入口；不要拦截系统边缘手势。
- 输入框/聊天输入避让软键盘；列表底部 `contentEndOffset = Layout.LIST_BOTTOM_CLEARANCE + bottomInset` 保持，内容不被 Dock 遮挡。
- 顶部处理状态栏/挖孔；横屏平板挖孔在侧边时，内容避开安全区（`expandSafeArea` 只对背景，不对文字/按钮）。

### 4.4 多端断点（手机 / 平板 / 竖屏回退）

官方横向断点：sm <600、md [600,840)、lg [840,1440)、xl ≥1440；但平板竖屏 736×1120 落 md、MatePad 11.5 S 横屏 1120×736 落 lg/sm。因此 V6.1 用「宽度 + 高度」两级判定，不只看宽度：

| 档位 | 条件（vp） | 设备例子 | 布局 |
|---|---|---|---|
| Compact | width < 600 或 height < 540 | 手机竖屏/横屏、小折叠外屏 | 单列；现有 Dock 冻结；20 边距 |
| Medium | 600 ≤ width < 840 且 height ≥ 540 | 平板竖屏 736×1120、折叠内屏 707/798、Pura X 内屏 | 单列为主；Dock 保持现有；洞察卡可 2 列（≥700）；**不做主从、不做三栏** |
| Expanded | 840 ≤ width < 1040 且 height ≥ 540 | 小尺寸平板横屏/分屏 | 左侧 88 导航轨（冻结）；两栏：待办主从、洞察两栏、AI 会话栏 + 对话；无右侧引用栏 |
| Wide | width ≥ 1040 且 height ≥ 540 | MatePad 1088×720 / 1120×736 / 1244×817 / 1317×865 / 1440×960 | 左侧轨 + V6 全布局：待办 36/64 主从；洞察两栏；AI 三栏（左 224 + 中弹性 + 右 204–220）；我的 1:2（已有） |
| Extra | width ≥ 1440 | MatePad Pro 13.2 横屏、PC 窗口 | 同 Wide；内容区加最大宽约束（正文单行不超过约 680–760，三栏按 `layoutWeight` 分配），不无限拉宽 |

- **不要**用 `isWide` 单独判断 `>=840`；现有 `Index.ets` 的 `isWide` 要加 `height >= 540` 守卫，避免部分手机横屏（落入 lg）被当作平板。
- 统一断点判定收敛到 `WindowMetricsService`（提供 `layoutTier(width, height)`），页面不再各自写 `windowSizeChange` 与 `@Env` 两套阈值；`@Env` 只负责触发刷新，档位判定调用同一函数。
- 平板两栏/三栏用 `Row + layoutWeight` 或 `GridRow`，禁止固定 px 宽导致 1120 与 1088 错位；每栏独立 `List/Scroll`，栏高用 `height('100%')`，不要为对齐硬撑空白。
- 竖屏平板 736×1120：保持单列 + 底部 Dock，页面内容自然滚动；不能把桌面三栏硬压进去。

### 4.5 文案与「AI 味」的真实产品化修订

- 删除/替换：
  - `BRIEF · NO. 052` → 真实日期区间或直接去掉装饰刊号；
  - `本周结论` → `近 30 天结论`（按现有 30 天统计口径）；
  - `大模型生成`（不可达） → `本地规则整理`；
  - `128 条 / 4 个群聊 / 62 / 38 / 18 / 10` 等演示数字 → 真实聚合或 `—`；
  - `执行清单 1/3` → `拆解建议`（无进度）；
  - `备注与附件` → 删除，换 `来源原文 / 提醒 / 日历`。
- 保留：
  - 大日期、主色光面、琥珀第二束光、01/02/03 编号、姓氏头像；
  - AI 空态「只在本机群消息里找答案，不联网、不上传」——与 `ApiClientService` 离线实现一致；
  - Dock 全部现有视觉与交互。

---

## 5. 实现批次与客观门禁

> 原则：每批只动约定文件；先编译/测试，再设备实测截图；没有设备/模拟器实跑的内容只能标 `NOT VERIFIED`，不得写「已通过」。执行者与验收分离，最终由独立验证方按门禁判定。

| 批次 | 内容 | 主要文件 | 客观门禁 |
|---|---|---|---|
| B0 确认 | 确认 §6 待确认项 + 本规范替换 V6 作为实现依据 | 本文件 | 用户确认；V6 旧稿保留不删 |
| B1 令牌与主题 | 8 套主题 + 旧 id 迁移 + `actionBg/onAction/accentText` + 琥珀 token + 字体默认改回 HarmonyOS Sans（衬线仅注册保留）+ Dock `materialColor` 随主题（只改颜色） | `constants/DesignTokens.ets`、`entryability/EntryAbility.ets`、`services/ThemeService.ets`、共用组件、`Index.ets`（仅 tint 行） | `hvigorw assembleHap` 成功；自测脚本通过；8 主题 × 浅/深 对比度脚本全过（正文 ≥4.5、大字/图标 ≥3）；旧 6 id 迁移用例通过；Dock 除颜色外 diff 为空；源码中 `SourceHanSerifCN` 只出现在注册与引语组件 |
| B2 手机四页 | 待办 / 洞察 / AI 助理 / 我的按 V6.1 重排；首页保持 | `TodoPage.ets`、`InsightsPage.ets`、`ChatPage.ets`、`ProfilePage.ets`、`TodoDetail.ets` | 编译通过；空态 + 有数据 + 深色各截图；无 9vp 功能文本；所有可点击热区代码审计 ≥40vp；页面底部不被 Dock 遮挡；无硬编码演示数字（grep 检查） |
| B3 平板适配 | `layoutTier` + Index 高度守卫 + 待办/洞察/AI 三栏阈值 | `WindowMetricsService.ets`、`Index.ets`、上述页面 | 在 1088×720、1120×736、736×1120、798×711 四个窗口尺寸下实测或截图；无横向溢出、无栏内空白块；840–1039 不出现三栏 |
| B4 数据补齐（如需） | DAO 聚合（countAll/群统计/最新时间）；结构化回答；一期检索片段 vs 二期 citations；每日简报排期 | `database/*Dao.ets`、`ChatPage.ets`、`InsightsPage.ets`、`ProfilePage.ets` | DAO 单测覆盖空库/单条/多条/去重；检索命中包含来源；所有界面数字与 SQL 聚合结果一致；不改变本地优先与离线边界 |
| B5 最终验收 | 构建 release HAP、全页截图、独立测试、文档同步 | `_workspace/dist/`、`docs/` | 构建成功 + SHA-256；验收清单逐项有证据；遗留项/未验证项明示；不得由实现方自判 `PASS` |

**本轮不做的事情：** 不改 ArkUI 业务代码；不迁移 Dock 到 HdsTabs；不引入第三方依赖；不恢复联网大模型；不新增权限；不动数据库 schema，除非 §6 的扩展项被确认；不改 `WidgetCard/LiveView` 的固定品牌紫（品牌资产，另立任务）。

---

## 6. 开工前需要你确认的 4 个决策

| # | 决策点 | 推荐选项 | 影响 |
|---|---|---|---|
| 1 | 待办详情「执行清单 / 附件 / 备注」 | **按现有能力改设计**：用「拆解建议 3 步（可加入待办）」+「来源原文 / 提醒 / 日历」，删除清单进度与附件 | 零 schema；最快上线；如坚持清单/附件，要新增表、字段、解析与迁移，属于新功能 |
| 2 | 高频事项 | **一期换成「高频来源」（真实群聊/类型 Top）**；二期再做离线主题抽取 | 一期纯前端可派生；主题抽取需新服务与验证 |
| 3 | AI 引用 / 查看原文 | **一期只做「本次检索命中片段」；二期扩展 id/来源并持久化引用** | 一期不动表；二期需改 `RetrievedItem/ChatMsg`，历史引用持久化还要 chat 表迁移 |
| 4 | 每日简报 08:00 开关 | **先隐藏开关**；若要保留，单独立「每日简报调度」任务，做完后开关才出现 | 不把没有触发的开关放进 UI；若实现需补设置、定时、幂等、权限与实测 |

默认采用推荐项；如你不反对，下一步按 V6.1 更新评审看板（改掉伪数据与超小字号、平板三栏阈值、玻璃卡降级），出修订截图供你确认，再启动 B1 写 ArkUI。

---

## 7. 评审稿数据与已有证据

- V6 看板：`docs/design/ui-v6-board.html`（156,577 bytes；`scriptSyntax PASS / markupIntegrity PASS / consoleErrors 0 / brokenImages 0`）；17 张截图在 `_workspace/.workbuddy/design_v6/final_v6/`。
- V6 规范：`docs/DESIGN-SYSTEM-V6.md`（保留作为历史评审稿）。
- 本轮静态核查：`build-profile.json5`、`entry/src/main/module.json5`、`entry/src/main/ets/pages/Index.ets`（Dock / Tabs / 断点）、`TodoPage.ets`、`TodoDetail.ets`、`InsightsPage.ets`、`ChatPage.ets`、`ProfilePage.ets`、`constants/DesignTokens.ets`（Themes / 字阶）、`services/ThemeService.ets`、`services/ApiClientService.ets`、`services/AIExtractService.ets`（`generateDailyBrief`）、`services/NotificationPushService.ets`（`pushDailyBrief`）、`resources/rawfile/SourceHanSerifCN-Regular.otf`。
- 本地 SDK：API 26 声明中存在 `@kit.UIDesignKit`（HdsTabs/HdsNavigation 等）与 `@ohos.arkui.uiMaterial`（`ImmersiveMaterial`）；`Text.fontFeature` 存在。**上述 HDS 能力本轮只做可用性核实，未写代码编译验证，不构成运行通过。**
- 体验环境限制：当前未连接模拟器/真机；V6 与 V6.1 的视觉/行为均未做设备运行实测，状态为 `NOT VERIFIED`；下一步 B1/B2 以实机或模拟器截图作为门禁证据。