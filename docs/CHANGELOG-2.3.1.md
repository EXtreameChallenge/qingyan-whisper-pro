# CHANGELOG 2.3.1（2300001）

> 类型：小版本修复（能力口径校准 + 可访问性 + 应用锁状态一致性）
> 基线：2.3.0（2300000，commit `4a8bb4f`）

## 修复项

1. **通知自动收录口径纠偏（P0 诚信修复）**
   - HarmonyOS 的 `ohos.permission.SUBSCRIBE_NOTIFICATION` 为受限 ACL 权限，仅面向企业主体、智能手表穿戴应用的官方管理 App 开放；普通个人应用无法读取其他应用通知。
   - `TriggerMethods` 中「通知监听自动收录」改为 `active: false`，明确写为「系统通知自动收录（未提供）」，并指引使用粘贴 / 安全剪贴板 / 系统分享；不再引导用户去系统设置开启不存在的「通知使用权」。
   - `SettingsService.isNotificationPermissionGranted()` 只检查本应用自身通知开关，不再依赖从未写入的 `notification_listener_granted` 本地标记（旧实现恒返回 false）。
   - `EntryAbility` 注释、README 功能清单与快速开始同步改为「多通道消息收录」，不再承诺系统通知监听。

2. **浅色模式可访问性对比度（P1）**
   - `color_text_tertiary` / `color_tag_other` / `color_priority_low`：`#847D8F` → `#6F6779`，在 `#FFFFFF`、`#FAF8FC`、`#F3EFF8`、`#F1E8F8`、`#FFF6D9` 上均 ≥ 4.5:1。
   - `color_due_soon` / `color_priority_medium` / `color_tag_important`：`#F59E0B` → `#B45309`；`color_overdue` / `color_priority_high` / `color_tag_mention`：`#EF4444` → `#D32F2F`，提升白底文字对比度。暗色模式色值保持不变。

3. **应用锁开启前置校验（P1 缺陷修复）**
   - 旧实现：无生物识别且未设密码时，`Toggle.onChange` 先把 `appLock` 与持久化状态写成 `true`，再提示去设密码；用户若取消设置，开关仍为开启，下次启动落入「模拟验证」。
   - 新实现：开启前先校验 `!hasBio && !hasPwd`，不满足时直接回退 `false` 并跳转密码设置页，不再出现「未设密码却已开启」。

4. **README 第二批口径同步**
   - 「本地助理 / AI 问答」已有 `ChatPage` 本地检索 + 离线兜底回答，标为已提供；「联网大模型」仍为规划中，当前仅华为账号登录联网。

## 自测

- `node scripts/selftest/run-message-split-test.mjs`：PASS 44 assertions。
- `node scripts/selftest/run-product-consistency-test.mjs`：新增 17 条断言，覆盖触发方式口径、受限权限声明、通知权限检测、对比度、应用锁前置校验与 README 口径。

## 仍待用户/环境验证

- `module.json5` 的 `client_id` 仍为 `PLACEHOLDER_HUAWEI_CLIENT_ID`；华为账号真实登录需用户在 AGC 创建同包名应用、登记签名 SHA-256 指纹并替换 Client ID。
- 运行期验证状态见 `_workspace/.agent-collaboration/reports/pro-231-release-report.md`。