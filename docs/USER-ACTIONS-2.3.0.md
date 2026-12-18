# Whisper Pro 2.3.0 — 需用户本人操作清单（USER-ACTIONS）

- 日期：2026-12-18
- 说明：以下事项涉及华为账号登录（AGC 控制台）、签名证书指纹或真机交互，只能由您本人完成；代码侧已按保守方案落地，未完成这些操作前：本地账号功能可正常使用；华为账号登录按钮在占位 client_id 下不会跑通真实授权（不崩溃、按错误码提示）。
- 包名：`com.notification.intelligence.pro`｜版本：2.3.0（2300000）

## 一、必须本人操作（华为账号登录跑通的最小集）

| # | 事项 | 具体操作 | 验收标准 |
|---|---|---|---|
| 1 | AGC 创建应用 | 登录 AppGallery Connect（HarmonyOS 开发者中心）→ 创建应用，包名填 `com.notification.intelligence.pro`（与 `AppScope/app.json5` 一致）；主体为个人开发者 | AGC 应用详情可见该包名 |
| 2 | 配置 SHA-256 证书指纹 | 在 AGC「项目设置 → 常规 → 应用信息/SHA256 证书指纹」分别添加**调试签名**与**发布签名**的 SHA-256 指纹（在 DevEco Studio 自动签名生成的本机 `.p12/.cer` 中导出查看） | 两个指纹均已保存；官方 FAQ: https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/faqs-signature-service-3 |
| 3 | 获取并替换 Client ID | 在 AGC 应用信息中复制 Client ID → 替换 `entry/src/main/module.json5` 里 metadata `name: "client_id"` 的 `value: "PLACEHOLDER_HUAWEI_CLIENT_ID"`（必须字面量字符串） | 编译产物 `entry/build/default/intermediates/res/default/module.json` 中 `client_id` 为真实值（非 PLACEHOLDER） |
| 4 | 真机/模拟器安装与账号授权实测 | 用与第 2 步指纹一致的签名构建并安装到设备 → 进入「我的 → 账号」→ 勾选协议 → 点「华为账号一键登录」→ 完成华为账号授权页（**动态验证码/授权确认由您本人操作**） | 返回 `HuaweiIDCredential`（unionID），账号页显示「华为账号」来源；再用本地账号登录退出切换各一次，验证数据隔离 |
| 5 | AGC 隐私声明与权限一致 | 在 AGC「隐私与合规」按实际收集项填写：账号标识（UnionID/OpenID 可选昵称头像）、账号服务 SDK「华为账号 SDK（华为软件技术有限公司）」；权限与包内一致（当前包内权限：INTERNET、GET_NETWORK_INFO、VIBRATE、ACCESS_BIOMETRIC、MICROPHONE、PUBLISH_AGENT_REMINDER、READ_CALENDAR、WRITE_CALENDAR；无 ACCELEROMETER） | AGC 隐私声明权限列表 = 包内 `module.json5` 列表 |
| 6 | 备案口径确认 | 纯本地应用仅华为账号登录联网是否触发 APP 备案要求，官方口径未核实；如后续计划上架/公开分发，请按华为及工信部要求确认 | 得到明确结论（本轮标 NOT VERIFIED） |

## 二、可选操作（不阻塞 2.3.0 收口）

| # | 事项 | 说明 |
|---|---|---|
| 7 | App Linking 深链 | 如需 `https://<域名>/...` 直跳页面：在 AGC 配置域名 + 托管 `/.well-known/applinking.json` + `module.json5` 加 `appLinking` 配置并确保签名指纹一致。未配置前现有 `targetPage`/`shortcutAction` 跳转不受影响 |
| 8 | Wear Engine（GT4 手表可选增强） | 如需「手表端模板通知」：用华为账号登录 AGC → 申请接入 Wear Engine，勾选「设备基础信息 + 消息通知」；审核通过后再评估接 `@kit.WearEngine` 模板通知代码（当前不写空壳/假代码）。不做表端应用、不申请 `SUBSCRIBE_NOTIFICATION` |
| 9 | 意图共享（小艺建议）平台登记 | 当前个人开发者无法在意图框架平台登记 `RecordIntelligence`，代码保留端侧调用并静默降级；如后续有企业主体，再在 AGC 登记意图 + 提供 `insight_intent.json` + module 声明 |
| 10 | 真机运行时回归 | 本轮 `hdc list targets` 为空、模拟器 UUID 故障未恢复，运行期效果全部 **NOT VERIFIED**；建议真机安装后按下列清单点一遍：通知监听自动收录 TODO 是否自动发布提醒、完成/删除待办是否取消提醒与日历、切换本地账号/华为账号数据是否隔离、低算力设备 Dock 是否走实色、语音输入在缺离线模型时的降级提示、通知分组/角标是否生效 |

## 三、签名与构建提示

- 仓库不含签名证书；`build-profile.json5`、`sign/` 已在 `.gitignore`。
- 命令行构建（PowerShell 示例）：
  ```powershell
  $env:DEVECO_SDK_HOME="C:\Program Files\Huawei\DevEco Studio\sdk"
  $env:NODE_HOME="C:\Program Files\Huawei\DevEco Studio\tools\node"
  & "C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
  ```
- 自测（Node 断言）：`node scripts/selftest/run-message-split-test.mjs`（退出码 0 为通过）。