# CHANGELOG 2.3.7（2300007）

> 类型：运行态缺陷修复（C 阶段模拟器补测续修）
> 基线：2.3.6（2300006，提交 `d566a8b`）
> 证据：三折叠模拟器 `Huawei_TripleFold` 单屏 1008×2232 / 单屏横屏 2232×1008 / 三屏 3184×2232 实拍（`_workspace/.agent-collaboration/reports/c-2.3.6-states/`、`c-2.3.6-matrix/`）

## 修复

1. **账号页“登录 / 注册”切换后选中高亮不刷新（`pages/AccountPage.ets`）**
   - 现象：打开「我的 → 本地账号」，默认登录态点「注册」后表单切换为 4 个注册字段，但绿色高亮仍停在「登录」；退出登录后再点「登录」同理，字段切回两个、高亮仍停在「注册」。
   - 根因：`@Builder modeTab(label, active, mode)` 的 `active` 是 @Builder 按值传参，ArkUI 不会随 `@Local mode` 变化刷新该形参，导致选中背景/文字色不更新。
   - 修复：删除 `modeTab` builder，把「登录 / 注册」两个 `Text` 内联到 `buildLoggedOut()` 的 `Row` 中，`fontWeight / fontColor / backgroundColor` 直接读取 `this.mode`。
2. **日历页「＋ 新建」胶囊底色与森野绿主题不一致（`pages/CalendarPage.ets`）**
   - 现象：月视图「＋ 新建」按钮沿用淡紫色 `color_tag_todo_bg` 底色配主题绿字，森野绿等主题下突兀。
   - 修复：引入 `getThemeAccentSoft()`，按钮底色改读当前主题的浅色强调底。
3. **单屏横屏 AI 助理欢迎区被挤压、压住输入栏（`pages/ChatPage.ets`）**
   - 现象：单屏横屏（约 336vp 高）下头部、欢迎标题、三张示例卡、快捷问题条和输入栏争抢高度，欢迎区内容溢出压到输入栏。
   - 修复：`welcomeBlock` 外层改为 `Scroll`，内部 `Column` 设 `constraintSize({ minHeight: '100%' })` + 居中对齐：高度充足时保持竖屏居中，空间不足时可滚动，不再遮挡输入栏；关闭滚动条、保留弹性回弹。
4. **三屏宽屏事项页头部居中错位（`pages/ItemsPage.ets`）**
   - 现象：三屏 3184×2232 下，事项页「待办 / 历史流水｜列表 / 日历」头部横跨整屏并居中，和左侧 1/3 宽的列表栏脱节。
   - 修复：头部 `Row` 在宽屏下宽度收束为 `33.3%` 并 `alignSelf(ItemAlign.Start)`，与左栏对齐；单屏仍 `100%`。
5. **三屏待办页筛选行「按时间」胶囊被裁切（`pages/TodoPage.ets`）**
   - 现象：三屏分栏后左栏较窄，「全部 / 未完成 / 已完成」筛选行再加「按时间」按钮时宽度溢出，右侧胶囊被裁切。
   - 修复：`wideMode` 下收窄列表左右 padding（20 → 12）、筛选行间距（12 → 6）、筛选胶囊左右 padding（16 → 10）与「按时间」按钮内边距（12 → 8），单屏保持原值。

## 验证

- 4 套 Node 自测全过：拆条 PASS 44、规则引擎 PASS 134、全链路 E2E PASS 112、产品一致性 PASS 31（2.3.7 构建前重跑）。
- `hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`：`CompileArkTS` 40s 通过、`PackageHap` 通过、`PackingCheck` 通过；末步 `SignHap` 仍因本机 `build-profile.json5` 明文口令触发 `00303117`，hvigor 整体返回 `BUILD FAILED`，独立 `tools/sign_hap.py` 签名成功（日志 `_workspace/.agent-collaboration/reports/build-2.3.7-final.log`）。
- 最终签名包：`_workspace/dist/WhisperPro-2.3.7-signed.hap`，8,049,564 B，SHA-256 `694A0B5017D10451DFF728F1C63075D72B4D74F18088A36104143C11A0BD4497`；`hdc install -r` 输出 `install bundle successfully`；`bm dump -n com.notification.intelligence.pro` 核对 `versionCode: 2300007`、`versionName: "2.3.7"`。
- 2.3.7 包实拍：单屏竖屏应用锁正常（`c-2.3.6-matrix/final237_launch.jpeg`）；单屏横屏 2232×1008 AI 助理欢迎区与快捷条、输入栏、Dock 无重叠，示例卡可滚动裁切显示（`c-2.3.6-matrix/final237_landscape_chat.jpeg`）；恢复单屏竖屏 1008×2232 正常（`c-2.3.6-matrix/final237_restored_single.jpeg`）。
- 2.3.7 同源 cfix2 包细项复测（`_workspace/.agent-collaboration/reports/`）：
  - 账号页：修复后注册模式绿色高亮在「注册」（`c-2.3.6-states/fix3_tab_register.jpeg`）、登录模式高亮在「登录」（`fix3_tab_login.jpeg`）；完成注册 → 已登录 → 注销弹窗取消 → 退出登录 → 重新登录 → 确认注销全流程，数据库核对 `local_account=0`、`external_account_mapping=0`，guest 业务数据未被认领/删除（`c-2.3.6-states/db_backup/`）。
  - 日历页：月视图「＋ 新建」变淡绿、29 日选中（`c-2.3.6-states/fix3_calendar_color.jpeg`）；日视图与新建日程底部弹层正常（`calendar_day.jpeg`、`calendar_new_event.jpeg`，仅验证弹层外观，未保存日程）。
  - InsightDetail 四个 tab（来源 / 时段 / 优先级 / 活跃度）与 History 有数据态实拍通过（`insight_detail_*.jpeg`、`history_with_data.jpeg`）。
  - 三屏事项页：头部「待办 / 历史流水」已从整屏居中改为贴左栏起点（`Text` bounds x=311），「列表 / 日历」位于左栏右端 x=875–1173，左栏「按时间」胶囊完整可见（`c-2.3.6-matrix/fix3_triple_items.jpeg`；对应布局 `fix3_triple_items.json`）。
  - 三屏 AI 助理：双栏布局与欢迎区正常、无重叠（`c-2.3.6-matrix/fix3_triple_chat.jpeg`）。
- D 阶段三平台推送（2026-12-30）：`main` 与 `feat/huawei-account-login` 已推送至 GitHub / GitCode / Gitee，三平台远端引用均指向本次文档更新后的分支 HEAD（提交记录见 `git log`；GitCode / Gitee 的 `main` 由 `e896b26` 快进）。

## 未验证（NOT VERIFIED）

- 真机运行、真实华为账号 AGC Client ID 登录。
- 双屏折叠态、平板竖屏、矮窗形态；InsightDetail / History / Calendar 错误态；其余 6 套主题与深色档全矩阵。
- Calendar 新建日程填写标题后的保存写入与详情联动（本轮只验证弹层外观）；History 页名「历史流水」但数据源只查 `getTodaySummary()` 的语义是否调整待产品确认；Calendar 新建日程弹层顶部栏未盖遮罩、Dock 浮在遮罩上的观感是否算缺陷待定。
- 本轮 2.3.7 正式包未重复走账号全流程与三屏事项实拍（细项证据来自同源代码的 cfix2 包）。