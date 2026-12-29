# 轻言 Whisper Pro · V7 全层级设计体系与原生落地规范

- 项目：`QingyanWhisperPro_WORK_20261211`（bundleName `com.notification.intelligence.pro`，HarmonyOS API 26，`deviceTypes: phone + tablet`）
- 日期：2026-12-25
- 状态：**设计评审稿完成**（看板 HTML + 45 张截图 + Playwright QA 37/37 通过）
- ArkUI 业务代码：**本轮未修改**（HEAD `304d43d`，`app.json5` 为 2.3.4）；真机 / 模拟器运行态：**NOT VERIFIED**
- 关联文档：`docs/DESIGN-SYSTEM-V6.1-HARMONYOS7.md`（原生落地审查与 4 个待确认决策）、`docs/DESIGN-SYSTEM-V6.md`（一级基线）

---

## 1. 本轮目标与结论

V6（「空间光感 II」）只覆盖了 5 个一级 Tab；用户指出二级、三级界面「寥寥草草或根本没做」，且要求「不是画网页稿，而是真正适配 HarmonyOS 7、对应后端」。V7 的结论：

1. **一级沿用 V6**：首页、事项（待办）、洞察、AI 助理、我的保持 V6 视觉基线；Dock 冻结，只允许 `materialColor` 随主题取色。
2. **完整补齐二层与三层**：新增 15 个二级 / 三级界面设计（连同 5 个一级基线共 20 个产品界面），加上 1 页 V7 设计规范，共 21 个看板 Tab；手机与平板两套专属版式全部出图。
3. **只画后端真实有的能力**：删除 V6 的 5 处「画了但后端/服务没有」的功能，并把 9 类字段映射明确分为「已有可画 / 需接或降级 / 删除或迁移」。
4. **V6.1 原生纠偏并入规范**：默认字体改回 HarmonyOS Sans、V6 的 48 处 CSS 玻璃降级为哑光纸卡、93 处 <12px 字号上调、Dock 只随主题变色、8 套多彩主题 + 对比度修订。
5. **设计评审证据齐全**：
   - 看板：`docs/design/ui-v7-board.html`（21 Tab，含 V7 规范页）
   - 正式截图：`_workspace/.workbuddy/design_v7/final_v7/` 共 **45 张**（22 张手机、16 张平板、7 张多彩 / 深色）
   - 自动化 QA：`_workspace/.workbuddy/design_v7/qa/qa_report_v7.txt`，**37/37 组 OK，0 坏图标，0 底部裁切，0 JS 报错**

> V7 是「先看设计稿确认，再改业务代码」的评审稿；下表的「状态」只描述设计稿与字段对齐状态，不等于 ArkUI 已实现。

---

## 2. 设计原则：V7 新增的四条层级规则

| 规则 | 内容 |
|---|---|
| ① 一级沿用 V6，Dock 冻结 | 首页大色块、待办大日期封面、洞察声纹、AI 封面、我的主题墙保持 V6。Dock 结构 / 尺寸 / 圆角 / 玻璃 / 5 项顺序 / `barOverlap(true)` + `barFloatingStyle(..., ImmersiveMaterial)` / 动效不动；仅把写死的紫色 `materialColor` 改为随主题。 |
| ② 二级：一张主色焦点 + 纸卡托底 | 详情页（待办详情 / 洞察明细）用一块主色光面承担唯一焦点（截止时间 / 30 天概览），其余全部哑光纸卡；设置与表单（应用锁密码、账号、隐私政策、新手引导）改为安静布局，最多一枚主色徽标 + 主按钮，不靠大色块撑场。 |
| ③ 三级：浮层轻、确认重 | 底部 sheet 只做一件事：新建日程只有标题 + 固定 09:00；导入面板突出原文与拆条；记录方式按可用性分组；危险操作（清空 / 注销 / 清空聊天 / 清除密码）统一居中确认，红染图标 + 说清后果 + 取消在左。应用锁遮罩全屏深色，不暴露通知摘要。 |
| ④ 只用后端真实有的能力 | 删除 checklist 1/3、备注附件、高频事项、AI 查看原文 / 引用标签、每日简报开关、BRIEF 编号、写死 128 条 / 4 群。拆解步骤持久化、检索片段等缺口在规范页标「需接 / 一期降级」，不把半成品画成已完成。 |

---

## 3. 全层级覆盖矩阵（20 个产品界面 + 规范页）

| 层级 | 界面 / 路由 | 手机 / 平板版式 | 真实后端 / 字段 / 约束 | 设计稿状态 |
|---|---|---|---|---|
| L1 | 首页 · Index | 手机：主色大色块 + 今日重点 + Dock；平板：左导航轨 + 双栏 | `loadCorpus()`；条数 / 群数 / 最近同步动态聚合，不写死 128 条 | 沿用 V6 + 纠偏 |
| L1 | 事项 · ItemsPage | 手机：分段 + 列表 / 日历 + Dock；平板：左 392 列表 + 右详情 | TodoPage / History / CalendarPage；视图切换只在「待办」分段出现 | 对齐真实逻辑 |
| L1 | 洞察 · InsightsPage | 手机：光面数据 + 24h 声纹 + 琥珀结论；平板：四区 | `InsightStats`；口径统一「近 30 天」 | 沿用 V6 |
| L1 | AI 助理 · ChatPage | 手机：封面 + 编号问题卡 + 回答卡；平板：三栏 | `ChatRecord`；`loadCorpus()` 仅 `getRecent(100)`；本地检索 + 本地规则 | 改口径：不称大模型 |
| L1 | 我的 · ProfilePage | 手机：个人卡 + 主题墙 + 暖卡；平板：294 菜单 + 主从 | `ThemeService`；每日简报开关先隐藏，BRIEF 编号删除 | 沿用 V6 + 纠偏 |
| L2 | 待办详情 · TodoDetail | 手机：单列 + 底部「标记完成」；平板：左紧凑列表 + 右双列（提醒 2×2） | `title / summary / dueTime / location / person / groupName / raw`；`TodoRemindBar`；`steps[].added` 仅内存 | 补齐；删 checklist / 附件 |
| L2 | 历史流水 · History | 手机：搜索 + 4 筛选 + 4 卡；平板：2 列卡 + 「已显示 4 / 6」提示 | `getTodaySummary()`；筛选固定 全部 / @我 / 待办 / 重要；左滑置顶 / 删除 | 真实字段 |
| L2 | 日历 · CalendarPage | 手机：月历 + 4 项日程；平板：左月历 + 右 4 项 + 当天节奏卡 | 月 / 日视图；`dueTime` 彩点；`createSchedule()` 仅标题 + 所选日 T09:00 | 真实字段 |
| L2 | 洞察明细 · InsightDetail | 手机：四段切换 + 条形列表；平板：左概览 + 右 9 行 | `heatmap / time / source / priority` 四类 30 天统计 | 真实 4 类 |
| L2 | 账号 · AccountPage | 未登录：华为账号 + 本地账号双路径；已登录：个人卡 + 资料 + 危险卡；平板两栏 | 本地账号（随机盐 + 摘要）；华为只存 UnionID；协议勾选、网络提示 | 保留原逻辑 |
| L2 | 应用锁密码 · AppLockPassword | 手机单列 + 安全说明卡；平板 560px 居中 | 4–6 位数字、二次输入、错误态、清除二次确认 | 不存明文 / 不上传 |
| L2 | 隐私中心 · PrivacyCenter | 手机：画报头 + 3 claim + 流程卡；平板：左画报右 claim + 流程卡 | 本地数据库；无广告 / 统计 SDK；仅华为登录授权联网 | 新增流程卡 |
| L2 | 隐私政策 · PrivacyPolicyPage | 手机：版本条 + 横向目录 + 正文；平板：左 196 目录 + 右正文 | `PRIVACY_POLICY_VERSION` / `PRIVACY_POLICY_UPDATED_DATE`；正文只迁移版式，不改语义 | 原文迁移 |
| L2 | 新手引导 · OnboardingPage | 手机：视觉 + 文案 + 底按钮；平板：左 6 步 + 右视觉与文案并排，按钮在右栏底部 | 6 步原文案；`from=settings` 隐藏跳过，末步按钮为「完成」 | 补齐平板按钮 |
| L3 | AI 会话抽屉 | 手机：304px 左侧抽屉 + 底层压暗；平板：常驻 256 会话栏 | `ChatRecord`；标题由首条内容推断；仅本机；清空需二次确认 | 真实字段 |
| L3 | 新建日程弹层 | 手机：底部 sheet；平板：460px 居中 sheet | 标题必填；日期取所选日；`dueTime` 固定 T09:00 | 空标题禁用保存 |
| L3 | 手动导入面板 | 手机：约 80% 高底部面板；平板：540px 居中 | 原文、拆条预览、勾选、语音 / 剪贴板 / 更多；按钮数随勾选动态 | 拆条数不写死 |
| L3 | 记录方式面板 | 手机：底部 sheet；平板：540px 居中 | `TriggerMethods` 8 项：应用内 3、系统入口 4、未提供 1 | 未提供不画假按钮 |
| L3 | 应用锁遮罩 | 手机 / 平板全屏深色遮罩 | `buildLockOverlay`；密码错误次数；系统指纹 / 面容识别 | 不显示通知摘要 |
| L3 | 系统确认弹窗 | 手机 / 平板居中 306px | 清空数据 / 注销账号 / 清空聊天 / 清除应用锁；取消在左、危险在右 | 统一 DangerDialog |

**真实路由核对**（`entry/src/main/resources/base/profile/main_pages.json`）：`OnboardingPage`、`Index`、`TodoPage`、`PrivacyCenter`、`InsightDetail`、`TodoDetail`、`CalendarPage`、`PrivacyPolicyPage`、`ChatPage`、`AppLockPassword`、`AccountPage` 共 11 条路由；`ItemsPage.ets` 与 `History.ets` 为嵌入组件，分别承载一级「事项」与二级「历史流水」。V7 的设计项已覆盖全部 11 条路由及所有嵌入组件 / 浮层。

---

## 4. 手机 + 平板：断点、壳层与版式

### 4.1 手机（宽度 < 600vp，或矮窗）

- 单列 + 悬浮 Dock：左右 14、距底 22、高 60、圆角 30、5 项、blur 28px，全部沿用 V6 / V5 冻结参数；内容可滚入玻璃下方并透出模糊。
- 二级页壳层：`subTop` 44–48vp 返回 / 标题 / 状态胶囊；左右边距 18vp，纵向 12–18vp；底部主操作独立悬浮条（如「标记完成」），不压 Dock。
- 三级浮层：底部 sheet 从状态栏下方（46px）开始，圆角 30 顶角 + 手柄；新建日程 / 记录方式随内容自适应，导入面板约 80% 高；遮罩压暗 + 轻模糊。
- 触控与字号：点击热区 ≥ 40×40vp（主按钮 46–48vp）；功能标签 ≥ 12vp，元信息最低 11vp；底部可点元素与 Home 指示条保持安全距离。
- 手机日历为容纳 4 条日程，月历格高 41px、日程卡 padding 7/9px；验证 390×844 下一屏可见 4 项且不压 Dock。

### 4.2 平板（宽度 ≥ 840vp 且高度 ≥ 540vp）

- 断点沿用 HarmonyOS 官方 sm < 600 / md 600–839 / lg 840–1439 / xl ≥ 1440，并加**高度守卫**：宽 600–839 或高度不足时退回手机单列 + Dock，避免手机横屏被当成平板。
- 一体式贴边导航轨 + 主从：左侧 88px 导航轨与壳层底色融合（非独立悬浮胶囊：无圆角外框、无外阴影、贴左/上/下边缘，仅右侧 1px 细分隔线），导航轨与右侧首个内容卡片统一保持 **24px** 间距（不贴边、不遮挡）；待办 / 历史 / 日历为「左列表 / 月历 + 右详情」；我的为 294 菜单 + 主从；AI 助理为 256 会话 + 对话流 + 引用栏。
- 把空间用满而不是放大留白：
  - 待办详情：左栏收起周条，未完成两组 + 已完成两行完整可见；右栏双列，提醒与日历 4 个操作收成 2×2 网格，步骤只留短标题避免窄列省略号。
  - 历史流水：2 列卡片网格 + 底部「已显示 4 / 6 条 · 向下滑动查看其余 2 条」提示条。
  - 日历：4 条当天日程 + 底部「当天节奏」卡（提示 15:00 交报告与 14–17 点检修撞车）。
  - 隐私中心：左 392px 画报头铺满；右栏 3 张 claim + 政策入口 + 三步数据流卡 + 联网边界。
  - 新手引导：左 6 步列表 + 右侧视觉与文案并排，文案列垂直居中，按钮紧随要点、不做「贴底孤零零」。
- 面板类保持居中窄列：应用锁密码 560px、新建日程 460px、手动导入 / 记录方式 540px，不随宽屏拉散。

---

## 5. 材质、字号、多彩主题与触区

### 5.1 材质：一屏一束光，玻璃降级

- 主色光面只给每屏唯一焦点：待办截止时间、洞察概览、隐私画报头、引导视觉、个人卡。
- 其余内容一律哑光纸卡；V6 的 48 处 CSS `backdrop-filter` 仅保留给 Dock、标题栏与系统弹层；ArkUI 落地用官方 `systemMaterial`，内容卡不用假玻璃。
- 卡片单层阴影，不加第三层描边或叠加投影。

### 5.2 字号与字体

- 全局默认字体改回 **HarmonyOS Sans**；删除 `EntryAbility.applyGlobalFont()` 的 `SourceHanSerifCN` 全局设定；宋体只经显式 `EDITORIAL_FAMILY` 用于每屏最多 1 处引语（如隐私画报头「你的数据只属于你。」）。
- V6 中 93 处 < 12px 字号全部上调：功能标签 ≥ 12vp，元信息最低 11vp；主标题 24–30（手机）/ 28–34（平板）；数字统一 tabular。
- V7 画布基线：手机 390×844（评审框 410×864）；平板 1088×720（评审框 940×616）。

### 5.3 8 套多彩主题与对比度

- 品牌紫保留为默认「鸢尾紫」；其余：海盐蓝 `ocean`、薄荷青 `mint`、落日橙 `sunset`、樱粉 `sakura`、森野绿 `forest`、莓果红 `berry`、星夜靛 `indigo`，均覆盖浅色 / 深色。
- 旧 `ThemeService` 6 套紫系迁移：`hearthly → violet`、`lavender → indigo`、`grape → violet`、`sakura → sakura`、`mist → ocean`、`clay → sunset`；新增 `mint` / `forest`；升 `SCHEMA_VER` 并一次性映射，未知 id 回落 `violet`。
- 对比度修订：浅色 `sunset` 白字压 accent 仅 3.78、`mint` 仅 3.87 → 主按钮使用 `accentDeep`（7.32 / 7.85）；琥珀暖色用深墨字 `#2B1600`（8.66）；深色档亮 accent 用深墨字、不压白字。新增 `actionBg / onAction / accentText` 语义令牌。
- 语义色：红=危险，绿=成功 / 可用 / 已完成，蓝=时间 / 位置，琥珀=时效 / 重要暖色；分类色只做标签、头像、图表、左侧条，不大面积铺底。

### 5.4 形状与触区

- 圆角：主色光面 32 / 面板 30 / 哑光纸卡 26–28 / 图标块 16 / 胶囊 999。
- 主按钮 46–48vp 高；列表行高 ≥ 48vp；图标按钮可点区域 ≥ 40×40vp；手机左右边距 18vp，平板 30vp。
- 图标只使用现有 Phosphor 图标集合（`chat-circle-text`、`microphone`、`note-pencil` 等），不画不存在的图标。

### 5.5 Dock 冻结清单

- 不改：结构、尺寸、圆角、玻璃、5 项顺序、`barOverlap`、`barFloatingStyle`、`ImmersiveMaterial`、动效。
- 只改：写死的紫色 `materialColor` → 随当前主题 accent 取色。
- 验收：真机 / 模拟器做 Dock 回归对照，任何结构改动视为不通过。

---

## 6. 状态矩阵（每屏必须交齐的通用状态）

| 状态 | 规范 |
|---|---|
| 空状态 | 不造假内容：空待办 →「把群消息粘贴进来…」+ 从群消息导入；历史 / 洞察空 → 引导导入；日历空 →「这一天暂无日程」；隐私政策长文底部渐隐 +「继续向下滑动阅读全文」。 |
| 加载状态 | 本地查询用骨架屏，不闪白屏；长列表与详情读取态独立，不阻塞页面壳层。 |
| 错误状态 | 读取失败给出明确原因与「重试」按钮，强调数据没有丢失；不展示数据库内部错误细节。 |
| 禁用与校验 | 新建日程标题为空时保存禁用；本地账号登录 / 注册必填校验与错误提示；应用锁 4–6 位数字、两次一致、错误次数提示；协议未勾选时华为登录按钮禁用。 |
| 成功反馈 / 危险确认 | 导入 / 保存 / 标记完成 / 加入待办用轻 toast 或行内「已加入」反馈；清空所有数据、注销账号、清空聊天、清除应用锁统一复用居中确认弹窗，确认词写清不可恢复范围。 |
| 权限 / 离线 | 本地导入、提炼、检索、提醒在无网络下可用；仅华为账号登录 / 授权 / 撤销需联网；提醒 / 日历按权限与额度失败时给出明确提示。 |
| 锁定与隐私 | 应用锁启用后启动即进入全屏深色遮罩；优先系统指纹 / 面容，不可用时回落密码；错误提示保留剩余次数；遮罩不显示任何群名或通知摘要。 |

---

## 7. 后端字段映射：能画的 / 要接的 / 删掉的

### 7.1 已有字段，可直接画（绿）

- **TodoItem 全字段 → 待办列表 / 搜索 / 详情**：`title / actionItem / summary / dueTime / location / person / groupName / sender / appName / category / priority / isCompleted / timestamp / raw`。详情「关键字段」只从这里取值；无 checklist、无附件、无备注。
- **TodoRemindBar 与权限 / 额度**：提醒我 / 取消提醒、加入日历 / 移出日历、每天 07:30 闹钟、导出 `.ics`；无 `dueTime` 时前三种禁用、`.ics` 仍可用；提醒与日历要按权限与额度失败提示。
- **历史 / 日历 / 洞察明细**：History = `getTodaySummary()` 四筛选 + 左滑置顶 / 删除；Calendar = 月 / 日视图 + `createSchedule()` 最小字段；InsightDetail = `heatmap / time / source / priority` 四类 30 天统计。

### 7.2 需要接后端 / 一期降级（黄）

- **本地拆解步骤持久化**：`TodoDetail` 当前点击后用本地规则生成 3 条，`steps[].added` 只在内存。落地时需写入 `TodoItem.steps` 或独立步骤表，并按真实原文生成、不固定 3 条；否则刷新后「已加入」会丢。
- **AI 引用一期只展示命中片段**：`RetrievedItem` 仅 `{ text, score }`，`ChatRecord` 只有 `role / content / timestamp`，无 id、来源、时间与 `citations`。一期只列检索命中片段，不画「查看原文 / 本次引用」；「大模型生成」分支不可达，文案统一「本地检索 / 本地规则整理」。
- **每日简报 08:00 先隐藏开关**：`AIExtractService.generateDailyBrief()` 与 `NotificationPushService.pushDailyBrief(content)` 存在，但全仓无调用点、无调度、无设置项。先不在 UI 画开关；接好调度与通知权限后再开放。
- **历史流水 `rawNotifications`**：已加载但未渲染，可在详情折叠展示原始通知（设计稿暂以来源原文为主）。
- **华为账号登录**：当前为占位配置，未配置真实凭据前保留占位与网络边界说明，不显示任何 Client ID / 签名信息。

### 7.3 删除或迁移（红）

- **删除后端没有的字段与入口**：
  - 待办详情「执行清单 1/3」checklist 表不存在 → 换「本地拆解步骤」；
  - 「备注 / 附件」无字段与解析 → 换来源原文 / 提醒 / 日历；
  - 洞察「高频事项」无 topic 聚合 → 换真实高频来源；「高频来源 62 / 38 / 18 / 10」不得写死。
- **删除写死的演示数字与文案**：
  - `BRIEF · NO. 052` 删除；
  - 「本周结论」改「近 30 天结论」；
  - 「128 条 / 4 群 / 最近同步」由数据动态聚合；
  - 导入按钮「提炼 2 条」随勾选数变化；
  - 空态和错误态不借用演示内容。
- **主题迁移**：`ThemeService` 当前 `SCHEMA_VER = 6` → 扩为 8 套并完成第 5.3 节的旧 ID 映射。

---

## 8. 落地批次与验收门禁

### 8.1 建议落地顺序（B0 → B4）

| 批次 | 内容 | 门禁产物 |
|---|---|---|
| B0 · 令牌与底座 | 默认字体改 HarmonyOS Sans、去全局衬线；8 套主题 light / dark 标量与旧 ID 迁移；补 `accent / actionBg / onAction / accentText` 对比度令牌；Dock `materialColor` 随主题；字号与触区统一上调。 | `DesignTokens.ets` / `ThemeService` 变更、构建通过、Dock 回归截图 |
| B1 · 壳层与开关逻辑 | ItemsPage 分段 / 视图切换按真实逻辑收敛（日历视图属于待办分段）；History 历史分段不显示视图切换；History / Calendar / InsightDetail 空、加载、错误态。 | 对应状态截图 + 单元 / 构建通过记录 |
| B2 · 二级页面 | TodoDetail（来源原文、本地拆解步骤、TodoRemindBar、状态操作）；Calendar + 新建日程；InsightDetail 四类；PrivacyCenter + 隐私政策；AccountPage + AppLockPassword；OnboardingPage。 | 每个路由手机 + 平板运行截图 |
| B3 · 三级浮层 | ChatPage 会话抽屉与清空确认；手动导入面板；记录方式面板；应用锁遮罩；统一 DangerDialog（清空 / 注销 / 清空聊天 / 清除密码）。 | 弹层 / 遮罩 / 确认框运行截图 |
| B4 · 验收回归 | 逐屏 ArkUI 对照、8 主题 × 明暗、手机竖屏 / 横屏、平板横竖屏与矮窗；Dock 回归；字阶 / 热区 / 无假按钮 / 无写死数字；真机与模拟器结果分开标注。 | 总检查清单 + 真机 / 模拟器证据包 |

### 8.2 验收门禁（全部通过才交付）

1. **界面一一映射**：20 个产品界面的每个路由、抽屉、弹层、遮罩在 ArkUI 中都有对应页面或组件与截图；不存在「看板有、App 没有」的入口。
2. **无假功能 / 无假数据**：checklist、附件备注、高频事项、查看原文、每日简报开关不出现；全部计数、条数、拆条数由 Service / DAO 动态计算；不写死 128 条 / 4 群 / 2 条。
3. **原生合规**：API 26、`deviceTypes = phone + tablet`；默认字体 HarmonyOS Sans（除 EDITORIAL 引语）；功能标签 ≥ 12vp；主热区 ≥ 40×40vp；内容卡不再满屏假玻璃；Dock 结构回归通过。
4. **离线与隐私**：本地导入、提炼、检索、提醒在无网络下可用；仅华为账号登录 / 授权 / 撤销路径联网；错误提示不泄露技术细节；文档不写任何 Client ID / 签名凭据。
5. **证据口径**：静态设计稿与代码完成标 `IMPLEMENTED / BUILD PASS`；只有模拟器或真机实测截图与命令通过后才标 `RUNTIME PASS`；未跑到的项明确标 `NOT VERIFIED`，不用「看起来完成」代替。

---

## 9. 本轮目检修复与 QA 证据

### 9.1 首轮目检后修复的布局 / 内容问题

| 屏 | 问题 | 修复 |
|---|---|---|
| 待办详情 · 手机 | 步骤副标题被省略号截断 | 缩短为「纸质版需本人签字 / 按学号-姓名命名 / 15:00 前交给张老师」，单行完整显示 |
| 待办详情 · 平板 | 右栏 4 个提醒按钮窄列压字；双列溢出 63px；左栏第二条已完成被裁 | 提醒改 2×2 网格；移除设计说明 note；步骤只留短标题；左栏收起周条，两组已完成完整可见；`flex:none` 防收缩 |
| 历史流水 · 手机 / 平板 | 历史分段错误显示「列表 / 日历」视图切换；平板底部空白大 | 按 ItemsPage 真实逻辑：历史分段不显示视图切换；平板加「已显示 4 / 6 条」提示条 |
| 日历 · 手机 / 平板 | 分段高亮错在「历史流水」；3 项日程下方留白大 | 改为「待办」分段高亮 + 日历视图选中；加入第 4 项真实日程「14:00–17:00 实验楼 302 检修」；节奏卡提示与 15:00 交报告撞车；手机压缩月历格 / 日程卡保持一屏不压 Dock |
| 隐私中心 · 手机 / 平板 | 底部留白多；平板印章溢出导致 QA 报 16px 裁切 | 新增「数据只在本机走一圈」三步流程卡填底；调整平板印章尺寸与位置；QA 裁切清零 |
| 新手引导 · 手机 | 视觉与文字整体偏上，下部留白约 200px | 手机 `ob-body` 垂直居中、视觉高度调到 252px，上下均衡 |
| 新手引导 · 平板 | 右键「上一步 / 下一步」按钮缺失，右栏下方空白大 | `obCopy(step, withFoot)` 补按钮；右栏文案垂直居中，按钮紧随要点下方 |
| 手动导入 · 手机 / 平板 | 底部「本地处理」锁图标与文字换行堆叠 | `.imp-meta span` 改 inline-flex + nowrap |
| 记录方式 · 手机 / 平板 | 底部设计说明 note 不在实际 App 且造成轻微裁切 | 删除 note；收紧密集行高 / 图标尺寸，9 项全部完整可见 |
| 账号 · 手机 / 平板 | 未登录 helper 末尾「文」孤字；平板 hero 副标题换行出现「设备」孤字 | helper 缩短为「仅在本机保存；密码用随机盐 + 摘要派生，不存明文」；副标题缩为「本地账号 · 仅保存在本机」 |
| 隐私政策 · 手机 | 章节标题「…范围」的「围」孤字 | `.pp-doc h3 { text-wrap: balance }` |
| 设计规范页 | 仍是 V6 旧规范 | 用 V7 `specPage()` 覆盖：层级地图、20 屏覆盖矩阵、断点、材质 / 字阶 / 主题、状态矩阵、后端字段映射、B0–B4 批次与验收门禁 |

### 9.2 自动化 QA（Playwright + 本机 Edge）

- 脚本：`_workspace/.workbuddy/design_v7/qa/qa.mjs`（`npm i playwright-core`）
- 命令：`Set-Location _workspace/.workbuddy\design_v7\qa; node qa.mjs | Set-Content qa_report_v7.txt`
- 结果：**37/37 组 OK；`badIcons:0` × 37；`clipped` 0 组；无 JS console / pageerror**。
- 覆盖：手机 22 组（5 一级 + 15 新屏 + 账号已登录 / 引导第 6 步）、平板 15 组（全部新屏）；装饰性光斑 / 背景线不计入布局溢出。
- 正式截图：`_workspace/.workbuddy/design_v7/qa/shoot_final.mjs` 输出 45 张到 `_workspace/.workbuddy/design_v7/final_v7/`（手机 22、平板 16、多彩 / 深色 7）；`ERRS none`。
- 规范页：`qa/specshot.mjs` 实测 `#specMount` 宽 1180、高 4424、无水平溢出、无 JS 报错，9 个分区截图见 `qa/shots/spec-00.png … spec-08.png`。

---

## 10. 文件与复现

| 文件 | 说明 |
|---|---|
| `docs/design/ui-v7-board.html` | V7 单文件看板；21 个 Tab（5 一级 + 15 二级 / 三级 + V7 规范页），可直接浏览器打开 |
| `_workspace/.workbuddy/design_v7/template.html` / `board.js` | V6 看板引擎复制件；`board.js` 仅改 2 处以支持新增屏与状态切换 |
| `_workspace/.workbuddy/design_v7/l2.js` | V7 新增 15 屏、导航分组、Notes、`specPage()` V7 规范页 |
| `_workspace/.workbuddy/design_v7/l2.css` | V7 新屏样式、规范页样式与目检修补补丁 |
| `_workspace/.workbuddy/design_v7/build.py` | 合并 template / board.js / l2.js / l2.css / `_icons.json` → `docs/design/ui-v7-board.html` |
| `_workspace/.workbuddy/design_v7/qa/qa.mjs` | 37 组 Playwright 布局 QA |
| `_workspace/.workbuddy/design_v7/qa/qa_report_v7.txt` | 最新完整 QA 报告 |
| `_workspace/.workbuddy/design_v7/qa/shoot_final.mjs` / `specshot.mjs` | 正式截图与规范页截图脚本 |
| `_workspace/.workbuddy/design_v7/final_v7/*.png` | 45 张正式评审截图 |

重建命令：

```powershell
Set-Location '_workspace\.workbuddy\design_v7'
node --check l2.js
python build.py
Set-Location qa
node qa.mjs | Set-Content qa_report_v7.txt
node shoot_final.mjs
node specshot.mjs
```

---

## 11. 与 V6.1 待确认决策的处理

V6.1 留有 4 个待确认决策；用户已授权「按你推荐的流程走」，V7 按推荐方案落在设计稿中，落地代码前建议用户逐条确认：

1. **执行清单 / 附件删改**：删除 checklist 与备注附件，换「本地拆解步骤（需持久化）+ 来源原文 + 提醒 / 日历」。
2. **高频事项替代**：洞察不再画「高频事项」topic 聚合，换真实高频来源。
3. **AI 引用两期**：一期只展示检索命中片段（`{ text, score }`），不画来源 / 原文链接；后续扩 `RetrievedItem` 与 `ChatRecord.citations` 后再做引用标签。
4. **每日简报 08:00 开关推迟**：服务方法存在但无调度与设置项，先在 UI 隐藏开关。

---

## 12. 限制与未验证（NOT VERIFIED）

- 本轮**未修改任何 `.ets` / ArkUI 业务代码**，所有 20 个界面的实现状态仍为设计评审稿；构建、模拟器 / 真机运行与真实交互未在本轮执行，统一标 `NOT VERIFIED`。
- 已登录账号页的华为账号分支仅设计占位；华为登录前置配置未验证。
- 设计稿使用拟真演示数据（张老师 / 学习委员 / 图书馆 / 实验楼 302 等），落地时必须由 Service / DAO 动态数据替换；文中已列明禁止写死的数字与文案。
- 平板断点与高度守卫、低高度横屏、字体缩放 / 无障碍大字体尚未在真机覆盖；需在 B4 实机验收补齐。
- V6 / V7 看板截图是 HTML 渲染稿，不代表 ArkUI 已实现同样视觉效果；下一步需按 B0 → B4 落地并逐屏出真机 / 模拟器对照截图。