# CHANGELOG 2.3.3（2300003）

> 类型：前端设计体系收口（小版本）
> 基线：2.3.2（2300002，commit `304d43d`）
> 验证设备：HarmonyOS 7.0.0 模拟器 `Pura X Max`（HDC `127.0.0.1:5555`）
>
> 注：2.3.4 的 V7 全层级重做在 2.3.3 基础上更新了部分界面布局与主题系统，本文件保留 2.3.3 当时的交付记录。

## 问题

2.2.0 / 2.3.0 新增功能落地较快，视觉层出现以下偏离设计体系的问题：

1. `AppButton` 未设置水平内边距，`wrapContent` 按钮文字紧贴圆角边缘；「提醒与日历」四个不同变体按钮挤成参差两行。
2. 账号页同时存在系统标题栏、自定义返回行、重复大标题三层头部；表单与按钮横向拉伸到整屏，宽屏留白失衡。
3. 应用锁密码页系统标题栏与页内大标题重复，输入框/按钮铺满整屏。
4. 新手引导使用 Emoji 作为图标，宽屏下卡片与按钮被拉到全屏宽。
5. 应用锁全屏遮罩的输入框与按钮宽度为 70% 屏宽，宽屏上呈三条巨大白条。
6. 新功能残留 Emoji 字符图标（语音、更多方式、批量勾选、关闭、统计卡），与 D-005「符号图标收口」不一致。

## 修复

1. **AppButton**（`components/AppButton.ets`）：增加 `left/right 18vp` 内边距，`wrapContent` 按钮不再文字贴边；`fullWidth` 不受影响。
2. **TodoRemindBar**（`components/TodoRemindBar.ets`）：改为 2×2 等宽操作格，统一 `AppButton` 变体（提醒我主按钮 / 加入日历与导出 .ics 次按钮 / 闹钟浅底按钮），卡片内边距走 `Spacing.CARD_PADDING`。
3. **AccountPage**（`pages/AccountPage.ets`）：移除自定义返回行与重复大标题；内容最大宽度 640vp 居中；华为账号卡片、本地账号卡片、档案卡片、改密/注销卡片统一 `Radius.CARD` + `ShadowToken.hearthCard` + `surface_glass`；表单与主按钮走 `AppButton` 与 `DesignTokens`。
4. **AppLockPassword**（`pages/AppLockPassword.ets`）：移除重复大标题；内容最大宽度 560vp 居中卡片；输入框/按钮内边距与圆角统一；错误状态使用 `color_danger`。
5. **OnboardingPage**（`pages/OnboardingPage.ets`）：6 步图标全部改为 `SymbolGlyph`（message_fill / checkmark_clipboard / lightbulb / clock_fill / mic_fill / person_fill）；图标底、要点卡、按钮统一 Token；内容与底部按钮最大宽度 560vp 居中；第 4 步文案如实说明代理提醒额度与日历/.ics 替代。
6. **应用锁遮罩**（`pages/Index.ets`）：改为 scrim + 360vp 居中卡片（`Radius.CARD` + `ShadowToken.modal.near`），输入框、按钮走 `AppButton` 与主题色；保留退出应用逃生路。
7. **Emoji 收口**（`pages/Index.ets`、`pages/ProfilePage.ets`、`pages/TodoDetail.ets`）：语音入口、更多记录方式、批量勾选/移除、弹层关闭、统计卡、主题选中、拆解错误提示替换为 `SymbolGlyph` 或 `Circle` 勾选态。

## 验证

- 自测：`PASS 44 assertions` + `PASS 22 assertions`，新增 G 组设计体系断言。
- 构建：`BUILD SUCCESSFUL`（`_workspace/.workbuddy\build-233.log`）。
- 模拟器：2.3.3 签名 HAP 安装后逐页截图核对（账号页、应用锁密码页、新手引导、待办详情提醒卡片、应用锁遮罩、首页导入卡）。

## 兼容性

- 未改动业务逻辑、权限、数据库与联网行为；账号/应用锁/提醒/日历服务调用保持原样。
- 视觉层仅使用既有 `DesignTokens` 与资源色，深浅色模式继续由资源对适配。

## 2.3.3 运行实测补充（2026-12-25，Pura 90 Pro Max 模拟器）

- 实测发现：`AppButton` 先调用 `.borderRadius()` 再调用 `.border()`，`border()` 会将圆角重置为 0，所有 `AppButton` 在模拟器上呈直角；已将顺序调整为 `.border(...) → .borderRadius(...) → .clip(true)`，并改用数值圆角（lg=24 / md=16）。
- 最终构建：`BUILD SUCCESSFUL in 34 s 424 ms`（`_workspace/.workbuddy\build-233-r4.log`）。
- 最终自测：消息拆分 `PASS 44 assertions`、产品一致性 `PASS 31 assertions`（`_workspace/.workbuddy\selftest-233-split-final.log`、`_workspace/.workbuddy\selftest-233-consistency-final.log`）。
- 最终签名 HAP：`_workspace/dist\WhisperPro-2.3.3-signed.hap`，7,921,404 bytes，SHA-256 `2955B02791CD9487D6266E738A6CEF70B61608C5E2FE495EF0CCF87258A3B6C9`。
- 模拟器实测（`const.product.model=emulator`、HDC `127.0.0.1:5555`）：
  - 安装 r4 包成功（`install bundle successfully`，设备端 versionName=2.3.3 / versionCode=2300003）。
  - 首页手动输入“明天下午3点前请提交报名表，地点在第一会议室，找王老师”并导入：待办 +1、今日情报 +1；卡片与详情解析出 2026-12-26 15:00、第一会议室、找王老师。
  - 待办详情「提醒与日历」4 个按钮呈 2×2 等宽圆角布局（`pro233_r4_remindbar.jpeg`）。
  - 账号页去掉重复标题、内容居中，登录按钮圆角正常（`pro233_r4_account.jpeg`）。
  - 应用锁密码页去重标题，保存/重置按钮圆角正常（`pro233_r4_lock.jpeg`、`pro233_r4_after_wake.jpeg`）。
  - 应用锁开启后强杀重启：360vp 居中卡片遮罩正常；错误密码显示红色“密码不正确（1/5），请重试”，输入 1234 解锁成功（`pro233_r4_lockscreen.jpeg`、`pro233_r4_wrongpwd.jpeg`、`pro233_r4_unlocked.jpeg`）。
  - 首次引导 1/6–6/6 已在 2026-12-25 初次安装时逐页截图验证（`pro233_onboard1.jpeg`–`pro233_onboard6.jpeg`）；最终 r4 仅调整 `AppButton` 属性顺序，引导步骤未改动。
  - 测试结束后已执行 `bm clean -n com.notification.intelligence.pro -d` 清除测试数据与 1234 测试密码。