# Whisper Pro 2.2.0（2200000）版本记录

> 发布日期：2026-12-17
> 范围：仅 Pro 版 `QingyanWhisperPro_WORK_20261211`（bundleName `com.notification.intelligence.pro`）
> 上架标准版 `NotificationIntelligence_WORK_20261107` 未改动（`git status` 中已跟踪文件修改数为 0）
> 版本类型：中版本（11 项新功能/界面体系调整，2.1.4 → 2.2.0）

## 一、11 项改动

| # | 需求 | 落地摘要 | 主要文件 |
|---|---|---|---|
| ① | 深色模式抹布感 | base/dark `color.json` 79/79 键一致；深色改中性紫黑（page `#100E14`、card `#1A1722`、card2 `#24202E`、card3 `#2E2938`、text1 `#F5F3F7`、text2 `#B6B0BE`、text3 `#8F8899`、divider `#2E2938`）；旧绿 `#0E1210/#171C19` 与暖棕沙色 0 残留；text3 对比度 5.62:1（≥4.5 AA） | `resources/base/element/color.json`、`resources/dark/element/color.json`、`constants/DesignTokens.ets` |
| ② | 多主题 | `Themes.ALL` 扩为 6 套：`hearthly`（品牌紫，默认）/`lavender`/`grape`/`sakura`/`mist`/`clay`；`ThemeService.SCHEMA_VER` 5→6，移除只允许 hearthly 的过滤 | `constants/DesignTokens.ets`、`services/ThemeService.ets`、`pages/ProfilePage.ets` |
| ③ | 登录注册 | 纯本地账号：RDB `local_account` 表 + Preferences `current_account_id` + Asset Store 存 salt(16B)+PBKDF2\|SHA256(10000 次/32B)；5 次失败锁 5 分钟；AppStorage `accountLoggedIn`/`accountNickname`；账号页与「我的」入口 | `services/AccountService.ets`、`pages/AccountPage.ets`、`pages/ProfilePage.ets`、`main_pages.json` |
| ④ | 小艺 AI 多维度 | 语音输入（AudioCapturer + systemSpeechRecognizer）、TTS 朗读、系统分享；对话页接入麦克风与朗读 | `services/VoiceInputService.ets`、`services/TtsService.ets`、`services/InsightShareService.ets`、`pages/ChatPage.ets` |
| ⑤ | 一次粘贴多条 | `splitMessages` 支持头部时间/昵称、去项目符号、纯多行每行一条、带头部续行追加、50 条上限；首页导入弹层多条预览、单条剔除、全部导入 / 合并为一条 | `utils/MessageSplitter.ets`、`pages/Index.ets` |
| ⑥ | 新手引导教程 | 6 步引导页；首启 `setLaunched()` 后 `replaceUrl` 首页；「我的→新手引导教程」带 `from:'settings'` 进入，末页仅 `back()` 不写标记 | `pages/OnboardingPage.ets`、`pages/ProfilePage.ets` |
| ⑦ | 修复提炼显示原文 | `SmartRefiner`：`normalizeForCompare`/`isLikelyCopy`/`refineTitle`/`refineSummary`；规则与 API 两路兜底；落库 summary 保证非空且非照搬；移除单句 summary 置空旧逻辑；TODO 不再因 actionItem 空丢弃 | `ai/SmartRefiner.ets`、`ai/AIExtractService.ets` |
| ⑧ | 实体解析扩类别 | 规则 12 类：`datetime/location/person/org/course/money/phone/email/url/file/activity/item`，与端侧 NLP 映射合并去重；模型新增 `entities` 字段；DB_VERSION 9→10 幂等补列；待办详情「更多信息」标签渲染 | `ai/EntityExtractor.ets`、`models/IntelligenceItem.ets`、`database/DatabaseHelper.ets`、`database/IntelligenceDao.ets`、`services/OnDeviceNlpService.ets`、`pages/TodoDetail.ets` |
| ⑨ | 多种触发记录消息 | 8 条 `TriggerMethods`（含语音/通知按钮；**摇一摇已按用户要求移除，同步移除 `ohos.permission.ACCELEROMETER`**）；3 个桌面快捷方式（记一条/看待办/看日历）；通知按钮「记一条」；服务卡片「＋记一条」；EntryAbility 路由 `shortcutAction`/`openImport`/`share` 拆条入库 | `constants/TriggerMethods.ets`、`shortcuts_config.json`、`entryability/EntryAbility.ets`、`services/ContinuationStateService.ets`、`services/NotificationPushService.ets`、`widget/pages/WidgetCard.ets`、`pages/Index.ets`、`module.json5` |
| ⑩ | 待办提醒/日历/闹钟 | `ReminderService`（CALENDAR/ALARM 代理提醒、通知开关检查、取消/查询、Preferences `reminder_store`）；`CalendarLinkService`（读写日历、移除、导出 .ics、`calendar_store`）；`TodoRemindBar` 四按钮接入待办详情；首页导入的新 TODO 自动 `scheduleForTodo`；权限 `PUBLISH_AGENT_REMINDER`/`READ_CALENDAR`/`WRITE_CALENDAR` | `services/ReminderService.ets`、`services/CalendarLinkService.ets`、`components/TodoRemindBar.ets`、`pages/TodoDetail.ets`、`pages/Index.ets`、`module.json5`、`string.json` |
| ⑪ | Dock 毛玻璃与沉浸光感 | `Tabs.barFloatingStyle` 全量参数：`barWidth{mediumBarWidth:560,largeBarWidth:720}`、`barSideMargin:24`、`barBottomMargin:dockBottom()`、`adaptToHandedness:true`、`maskColor:Transparent`、`maskHeight:120`、`systemMaterial:ImmersiveMaterial{THIN, materialColor, colorInvert:false, applyShadow:true, interactive:true, lightEffect:{color:accent}}`；grain 透明度随主题 `isDark ? 0.02 : 0.04` | `pages/Index.ets` |

## 二、证据

- 构建：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`
  - 日志：`_workspace/.workbuddy/build-220-4-noshake.log` → `BUILD SUCCESSFUL in 27 s 952 ms`（最终版：删摇一摇+ACCELEROMETER 后）；前序：`_workspace/.workbuddy/build-220-3.log`（含 MessageSplitter 纯多行修复）、`_workspace/.workbuddy/build-220-2.log`（首次成功）、`_workspace/.workbuddy/build-220-1.log`（失败：ReminderService 两处未类型化字面量，已修）
  - 产物：`entry/build/default/outputs/default/entry-default-unsigned.hap`（7,696,964 字节，未签名，SHA-256 `63521B694762929BA024FE5B0611692B3BED7EA23BC428C1483CAF3D6520ABE5`）
- 纯函数自测：
  - `MessageSplitter`：`_workspace/.workbuddy/design-1217/selftest/test-split.mts` 8 组样例（头部解析、纯多行每行一条、项目符号剥离、续行追加）通过
  - `SmartRefiner`/`EntityExtractor`：`_workspace/.workbuddy/design-1217/w2-refine-replica.mjs` 5 组样例通过
- 调研：`_workspace/.workbuddy/research-1217/R1-ui-material-theme.md`、`R2-xiaoyi-triggers.md`、`R3-reminder-account-parse.md`
- 设计与实现报告：`_workspace/.workbuddy/design-1217/DESIGN-pro-optimization.md`、`W1~W5-*-report.md`
- 独立审查：`_workspace/.agent-collaboration/reviews/pro-2200-independent-review.md`

## 三、NOT VERIFIED（无模拟器/真机连接，`hdc list targets` 为空）

- 深色/6 套主题/Dock 材质实际观感；系统提醒到期触发、wantAgent 回跳携带 todoId、闹钟重复、日历授权与写入、.ics 外部导入
- 语音 ASR/TTS 真机链路（`online:1` 离线模型与网络边界）、分享面板、快捷方式/通知按钮/服务卡片真机显示
- 账号注册/登录/改密/Asset Store 端到端、DB 9→10 实机迁移、新手引导首启路由
- 端侧 NLP 实体识别实机效果

## 四、已知风险 / 待后续

- 自动 `scheduleForTodo` 仅挂在首页手动/分享导入路径；通知监听自动收录路径未挂
- 本地账号为单账号档案，未做按 `account_id` 的数据隔离
- 语音识别 `online: 1`（系统语音引擎）与「纯单机」定位边界待评估；无 INTERNET 权限时需确认降级表现
- 意图共享（insight intent share）未建 `insight_intent.json` 与平台登记