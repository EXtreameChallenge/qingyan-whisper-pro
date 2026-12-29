# DESIGN-UI-V2 · Whisper Pro 前端设计体系（方向 A：HarmonyOS 原生通透风）

> 版本：2.3.4（2300004）起执行
> 适用：Whisper Pro（`com.notification.intelligence.pro`）全部 ArkUI 页面
> 参考：HarmonyOS Design 官方规范（空间美学 / 沉浸光感 / 鸿蒙黑体 / 圆角与间隔参数）、HarmonyOS UX 体验标准

## 1. 一句话方向

**一套无衬线（HarmonyOS Sans）、一套品牌紫强调色、纯白卡 + 发丝描边 + 轻影、克制圆角。**
不要多套视觉语言混搭；不要为了“丰富”加大阴影、渐变、衬线大数字；一个屏幕只留一个主行动点。

## 2. 颜色（只走语义资源）

- 页面底：`color_bg_page`
- 卡片底：`color_bg_card`（纯白）；禁止在卡片上用 `backgroundBlurStyle`（除非是 Dock 这类浮层）
- 输入/浅底：`color_input_bg`
- 主文字：`color_text_primary`；次文字：`color_text_secondary`；说明：`color_text_tertiary`
- 描边：`color_card_hairline`（1vp）；分隔线：`color_divider`（0.5vp）
- 强调色：`this.tone.accent` / `this.tone.accentSoft`（由 6 套主题预设派生）；危险：`color_danger`
- **新代码禁止写死 hex**（现存 88 个历史硬编码在 P2 逐步清零）

## 3. 字阶（`TypeScale`，禁止 11.5 / 13.5 / 23 这类散值）

| Token | 字号 | 字重 | 典型用途 |
|---|---|---|---|
| PAGE_TITLE | 26 | Medium | 页面大标题（我的、首页问候一级） |
| HERO | 22 | Medium | 首页问候、大数字 |
| TITLE | 17 | Medium | 卡片标题、账号昵称 |
| SUBTITLE | 15 | Medium | 分组主文案、输入框、主按钮、情报摘要 |
| BODY | 14 | Regular | 正文 |
| FOOTNOTE | 12 | Regular | 列表副文案、元信息、分区标题 |
| CAPTION | 11 | Regular | 说明、标签、时间戳 |
| MICRO | 10 | Regular | 极小标注 |

- 正文字体一律 `Typography.SANS_FAMILY`；**思源宋体（`Typography.FAMILY`）不再用于数字、正文、按钮、标题**。
- 行高：正文 15fp → 24；说明 12fp → 18；标题 22 → 28。

## 4. 间距 · 圆角 · 阴影

- 间距：4 的倍数（4 / 8 / 12 / 16 / 20 / 24 / 32）；卡片内边距 16~18；页面左右边距 20。
- 圆角：主卡 `Radius.CARD = 24`；内层 `CARD_INNER = 20`；输入框/小按钮 `BUTTON = 12`；胶囊 `CAPSULE = 999`。
- 阴影：卡片只用 `ShadowToken.hearthInner`（如无必要可不用阴影，靠发丝描边分层）；禁止双层 `raised.near + far`。
- 热区：图标按钮 ≥ 44×44vp；可点行 ≥ 48vp 高。
- 底部悬浮 Dock 之上：滚动容器保留 `contentEndOffset(Layout.LIST_BOTTOM_CLEARANCE + bottomInset)`；首屏空态/末项必须能在 Dock 之上完整显示。

## 5. 组件规则

- **按钮** `AppButton`：文案无衬线 14fp Medium；primary 主题色胶囊；secondary 白底 + 描边；不要给按钮加阴影。
- **卡片**：`color_bg_card` + 1vp `color_card_hairline` + `Radius.CARD`；卡片间距 12vp。
- **列表行**：标题 15 SUBTITLE + 副标 12 FOOTNOTE；尾部统一 `SymbolGlyph($r('sys.symbol.chevron_right'))` 15~16fp `color_text_tertiary`；禁止文字 `›`。
- **图标**：只用 `SymbolGlyph`（系统符号），同一层同一字号；禁止 Emoji 当图标。已验证可用：house / house_fill、checkmark_clipboard(_fill)、square_grid_2x2、square_fill_grid_2x2、message(_fill)、person(_fill)、doc_text、doc_plaintext、lightbulb、mic(_fill)、xmark、checkmark、checkmark_circle_fill、chevron_left/right/up/down、plus、clock(_fill)、pin、star(_fill)、exclamationmark_circle、paperplane_fill、arrowshape_turn_up_right_fill。
- **空态** `EmptyState`：40fp 符号 + 15fp 标题 + 12fp 副标；有上方主入口时不再重复放按钮。
- **分区标题**：12fp Medium `color_text_secondary`，左对齐，上间距 20、下间距 8。
- **页面头部**：每个一级 Tab 必须有明确的大标题（首页=问候 + 日期；我的=「我的」+ 副标）。

## 6. 首页信息结构（2.3.4 基线）

```
[画报卡] 问候+日期 ......... ● 本地运行
         待办 | 已完成 | @我 | 重要   (22fp 无衬线数字)
         (近 7 天活跃细柱：仅当有数据)
         ─────────────
         本地简报正文（15fp / 24 行高）
         [待处理提示] ......... 本地生成
[导入卡] 导入一条群消息 ........ 语音  更多›
         [ 粘贴群消息… ]
         [ 导入并提炼 ]（主题色胶囊 44 高）
[工具行] 数据洞察 ›
[分类条] 全部 / @我 / 待办 / 重要 / 其他  (34 高胶囊)
[信息流] 情报卡（白卡 + 描边，间距 12）或 空态
```

## 7. 「我的」页信息结构

```
我的
账号、安全与偏好
[账号卡] 头像 52 + 未登录/昵称 17 + 副标 12 + ›
安全与隐私
  [应用锁 Toggle] / [应用锁密码 ›] / [隐私与安全中心 ›]
个性化
  [主题色        品牌紫]
  ● ● ● ● ● ●  (44 热区色板，选中 36 环 + 白勾)
关于
  [新手引导教程 ›] / [版本号] / [清空所有数据]
Whisper Pro · 本地优先，数据只留在你的设备上
```

## 8. 交付前检查（每次 UI 改动）

1. `node scripts\selftest\run-message-split-test.mjs` → PASS；
2. `node scripts\selftest\run-product-consistency-test.mjs` → PASS；
3. `hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon` → BUILD SUCCESSFUL；
4. 签名并 `hdc install -r`，模拟器实拍：改动页 + 滚动到底 + 关键交互（切换/输入/返回）；
5. 自查：无 Emoji 图标、无文字箭头、无新写死 hex/字号、热区 ≥44、最后一项不被 Dock 遮挡；
6. 未实拍项写 NOT VERIFIED，不口头宣称通过。

## 9. 剩余路线

- **P1（已完成）**：`TypeScale`、`Radius.CARD=24`、首页 + 我的页重做、AppButton/EmptyState/Onboarding 字体统一。
- **P2（待做）**：待办 / 洞察 / AI 助理 / 账号页等剩余页面的衬线清理与卡片统一；硬编码色值/字号清零并纳入 selftest 断言；深色模式与宽屏实拍。
- **P3（待做）**：统一 24vp 线性图标规范、空态/引导插画、骨架屏、转场动效、触感反馈；截图视觉基线回归。