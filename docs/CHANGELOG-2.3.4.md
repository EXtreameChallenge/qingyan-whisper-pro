# CHANGELOG 2.3.4（2300004）

> 类型：V7 全层级 UI 重做 + P0 基线清理（取代 12-25「方向 A」局部 UI 稿）
> 基线：2.3.3 工作区（2300003，未提交；其上叠加本次改动）
> 验证设备：HarmonyOS 7.0.0 模拟器（`const.product.model=emulator`）；真机 **NOT VERIFIED**

## 口径更正（2026-12-29）

本文件原为 2026-12-25 的「方向 A：HarmonyOS 原生通透风」局部改造记录。2026-12-27 用户拍板后，2.3.4 实际落地为 **V7 全层级 UI 重做（B0→B4）+ P0 基线清理**，并非旧稿的局部色板/卡片降重。下方旧稿保留作历史存档，不再代表 2.3.4 实际交付。

## V7 实际落地（B0→B4）

1. **设计系统与主题（B0）**
   - 8 套 canonical 多彩主题（`violet` 鸢尾紫 / `ocean` 海盐蓝 / `mint` 薄荷青 / `sunset` 落日橙 / `sakura` 樱粉 / `forest` 森野绿 / `berry` 莓果红 / `indigo` 星夜靛），每套含浅色/深色 tone 与对比度令牌；`ThemeService` 迁移旧主题 id（hearthly/grape→violet、lavender→indigo、mist→ocean、clay→sunset），未知值回落 violet。
   - 全局默认字体改为 HarmonyOS Sans；新增字阶与圆角刻度；卡片改为哑光纸卡 + 发丝描边，去除假玻璃与重阴影；Dock 结构冻结，仅 `materialColor` 随主题 `accent` 取色。
2. **全层级界面（B1–B3）**
   - 覆盖 5 个一级界面（首页 / 事项 / 洞察 / AI 助理 / 我的）+ 15 个二级、三级界面与浮层（待办详情、历史、日历、洞察明细、账号、应用锁密码、隐私中心、隐私政策、新手引导、会话抽屉、新建日程、手动导入、记录方式、应用锁遮罩、统一 `DangerDialog`）。
   - 手机与平板（≥840vp × ≥540vp 主从布局）两套版式；补齐空态/加载态/错误态；不画后端没有的假功能（无 checklist / 附件 / 高频事项 / 写死数字）。
   - 新增 `components/DangerDialog.ets` 统一危险确认；新增 `services/TaskStepsStore.ets` 持久化本地拆解步骤。
3. **P0 基线清理**
   - 移出 HiFi 壳屏与云端 AI 网关（`server/`、`CloudGatewayService`、`GatewayDefaults`、相关脚本与 rawfile 图标素材），备份保留在不入库的本地归档区，未删除。
   - `AIExtractService` / `ApiClientService` / `AIGreetingService` / `PrivacyCenter` / `AccountPage` / `ChatPage` / `TodoDetail` 等恢复本地规则口径；除华为账号登录（Account Kit）外的联网能力与外部端点不进入主源码树。

## 验证

- 自测：`run-message-split-test.mjs` PASS 44；`run-product-consistency-test.mjs` PASS 31。
- 构建：`CompileArkTS`、`PackageHap` 完成；hvigor 末步 `SignHap` 因本机 `build-profile.json5` 明文口令报 `00303117`（环境问题，非代码失败），整体仍为 `BUILD FAILED`；最终包使用 `tools/sign_hap.py` 独立签名。
- 模拟器：安装 → 冷启解锁 → 导入 → 拆条 → 待办/历史/日历/详情/本地拆解 → 洞察 → 本地检索问答 → 应用锁 → DangerDialog 主链路实拍通过；本地验收证据留存于不入库的 `_workspace` 归档。
- 设计侧：V7 看板 21 个 Tab、45 张评审截图、37/37 组 QA 通过（设计稿证据，不等于真机验收）。

## 未验证（NOT VERIFIED）

- 真机运行（现有运行证据全部来自模拟器）。
- 8 套主题 × 明暗全矩阵：仅鸢尾紫、落日橙浅色有实拍，其余 6 套与深色档未逐一实拍。
- 手机横屏 / 平板竖屏 / 矮窗；注销 DangerDialog、Onboarding 平板、InsightDetail/Account 手机端、手动导入面板平板端、History/Calendar/InsightDetail 错误态未实拍。
- 华为账号真实 AGC Client ID 登录（`client_id` 仍为占位值）。

> 2.3.5 在该工作区之上修复了可执行任务链路（见 `docs/CHANGELOG-2.3.5.md`）。

---

# 历史存档：2026-12-25 方向 A 旧稿（已被 V7 取代）

> 以下为 12-25 旧稿原文，仅作历史留档，不代表 2.3.4 最终交付；其中“6 套主题/6 色点”“方向 A”等描述均已被 V7 8 套主题与全层级重做取代。

## 诊断（改造前证据）

- 设计 token 有文件但被绕过：`entry/src/main/ets` 全量扫描到 **88 个硬编码 hex 色值、25 种 fontSize 字面量（9~48）、17 种 borderRadius（2~28）、10 种 padding 字面量**。
- 设计语言混搭：暖白/沙色（Hearthly）+ 品牌紫 + 深色渐变卡片 + 思源宋体 96/30fp 大数字同时出现；6 套主题颜色差异过小。
- 层级缺失：「我的」页顶部没有页面标题，直接是灰色小字“账号”；统计卡 4 个大号 `0` 占满首屏。
- 质感层缺失：只有 SymbolGlyph 图标替换，空态/标题/按钮仍大量使用衬线字体；空态主按钮与导入卡主按钮重复。
- 工程侧：`Index.ets` 2951 行，页面级重构成本高（本轮只做局部改造，不做整页重写）。

## 改动

1. **`constants/DesignTokens.ets`**
   - 新增 `TypeScale` 字阶（PAGE_TITLE 26 / HERO 22 / TITLE 17 / SUBTITLE 15 / BODY 14 / FOOTNOTE 12 / CAPTION 11 / MICRO 10）。
   - `Radius.CARD` 28 → 24（贴齐 HarmonyOS 官方卡片圆角刻度）；内层 20 / 面板 18 / 按钮 12 不变。
2. **`components/PosterHeader.ets`（首页画报卡）**
   - 去掉浅色渐变底 → 纯白卡 + 1vp 发丝描边 + `ShadowToken.hearthInner` 单层轻影。
   - 去掉 30fp 衬线 900 数字 → 无衬线 22fp Medium；去掉呼吸光球动画，改为静态「● 本地运行」胶囊。
   - 简报正文：衬线 17fp → 无衬线 15fp / 24 行高；分隔线、统计列左右分隔线重排（避免分隔线贴住数字）。
   - 近 7 天活跃柱：全 0 时隐藏；有数据时细柱 14vp（旧版整排大色块）。
   - 删除调用方不再使用的 gradientTop/Mid/Bottom/glow 参数。
3. **`pages/Index.ets`（首页 + 应用锁遮罩）**
   - 导入卡：去掉玻璃模糊与双层重阴影，改纯白卡 + 发丝描边；输入框高 44vp、按钮高 44vp 胶囊；「更多方式 ›」收为「更多 + chevron_right 符号」；内边距 20→18，margin 16/24→12/16。
   - 工具行「数据洞察」：衬线 `›` → `sys.symbol.chevron_right`，标题 15fp Medium / 副标 11fp，去阴影。
   - 分类条：字号 13fp 无衬线；高度固定 34vp。
   - 空态：去掉与导入卡重复的「导入一条群消息」按钮，副标缩短。
   - 情报卡：标题/摘要/元信息全部无衬线（摘要 15fp Medium），padding 20→16，间距 16→12；分享 `↗` 文本 → `sys.symbol.arrowshape_turn_up_right_fill`；去阴影改描边。
   - 「累计统计」提示卡：AppText（衬线）→ 无衬线 15/12/11，40→36 图标底，关闭热区 32×32；容器统一白卡 + 描边 + 24 圆角。
   - 应用锁遮罩标题：「应用锁」衬线 → 无衬线 22fp Medium（遮罩 360vp 最大宽度与逻辑未动）。
4. **`pages/ProfilePage.ets`（「我的」页）**
   - 新增 `pageHeader()`：「我的」26fp Medium + 副标「账号、安全与偏好」；窄屏列表与宽屏右栏均显示。
   - 分区标题统一 `sectionTitle()`：12fp Medium 次级文字色；去掉“账号”小标（由大标题承担）。
   - 账号卡：头像 46→52vp（未登录底改为 `color_input_bg`），昵称 17fp，副标 12fp，`›` → `chevron_right` 符号；文案缩短避免截断。
   - 安全与隐私：三行统一 15fp + 12fp 副标、14vp 纵向内边距；`›` → `chevron_right`；应用锁 Toggle 逻辑、守卫与提示原样保留。
   - 个性化：6 行列表 → 横向色板（6 个 26vp 色点 + 36vp 选中环 + 白色勾），行高 44vp，右上角显示当前主题名；点击即 `setTheme()`。整块高度由约 320vp 降到约 110vp。
   - 关于：标题/副标统一无衬线，`›` → `chevron_right`；新增 `brandFooter()`（Whisper Pro / 本地优先）。
   - 所有卡片：`color_surface_glass` + 阴影 → `color_bg_card` + 1vp 发丝描边（无阴影）。
5. **`components/EmptyState.ets`**：AppText（衬线）→ 无衬线；图标 48→40、间距/内边距收紧；保留可选按钮能力。
6. **`components/AppButton.ets`**：按钮文案字体 `FAMILY`（衬线）→ `SANS_FAMILY`（系统无衬线，全局生效）。
7. **`pages/OnboardingPage.ets`**：引导页步骤标题衬线 → 无衬线 24fp Medium。
8. **版本/文档**：`AppScope/app.json5` 2.3.3 → 2.3.4（2300004）；README 版本徽章/版本线/更新摘要；AGENTS.md 版本线从 2.3.0 修正为 2.3.4；新增 `docs/DESIGN-UI-V2.md`。

## 验证

- **自测 PASS**：`node scripts\selftest\run-message-split-test.mjs` → `PASS 44 assertions / ALL ASSERTIONS PASSED`；`node scripts\selftest\run-product-consistency-test.mjs` → `PASS 31 assertions (product consistency + accessibility)`。
- **BUILD PASS**：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon` → `BUILD SUCCESSFUL in 36 s 905 ms`（exit 0，日志 `_workspace/.workbuddy\build-ui234-4.log`）。
- **签名产物**：`_workspace/dist\WhisperPro-2.3.4-signed.hap`，7,915,477 B，SHA-256 `09522BE177059982CE786059645EB57F1A3ACA41118AAA6AE15446C9C97B232B`。
- **模拟器实测（RUNTIME PASS，仅限以下核对项）**：
  - 安装 `hdc install -r` 成功；设备 `const.product.model=emulator`；
  - 首页空态：`暂无情报` 与副标完整落在 Dock 上方（`_workspace/.workbuddy\ui234_final_home.jpeg`）；
  - 「我的」页：标题、账号卡、安全组、色板、关于均正常渲染（`_workspace/.workbuddy\ui234_final_profile.jpeg`）；滚动到底后品牌页脚 bounds `y 2230~2335`，Dock 顶约 `y 2482`，无遮挡（`_workspace/.workbuddy\ui234_profile_bottom.jpeg` / `ui234_profile_bottom_layout.json`）；
  - 主题色板点击第 2 个色点：`theme_style` 的 `preset_id` 变为 `lavender`，右上角标签变为「薰衣草紫」，Toast「主题已切换」；再点回第 1 个恢复 `hearthly`（`_workspace/.workbuddy\ui234_theme_switched.jpeg`）。
- 兼容性：未改业务逻辑、数据库、权限、联网、账号/应用锁服务调用；只动样式、字体、布局与静态文案。

## 未验证 / 留待后续（不宣称完成）

- **NOT VERIFIED**：深色模式（未切换系统深色实拍）、宽屏断点（>=840vp Master-Detail 右栏）、有情报数据时的首页卡片态、其他 Tab（待办/洞察/AI 助理）的旧衬线样式。
- 全项目硬编码色值/字号清理（88 色 / 25 字号 → 目标：仅走 token）属 P2，尚未开始；本轮只保证新改区域不再新增硬编码字号。
- 本轮仅在模拟器验证，未上真机。