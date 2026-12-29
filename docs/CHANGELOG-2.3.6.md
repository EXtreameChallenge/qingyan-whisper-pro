# CHANGELOG 2.3.6（2300006）

> 类型：运行态缺陷修复（C 阶段模拟器补测发现）
> 基线：2.3.5（2300005）
> 证据：3184×2232 三折叠平板模拟器实拍（`_workspace/.agent-collaboration/reports/c-2.3.5/`）

## 修复

1. **主题色切换后 Dock 选中胶囊滞后一套主题（`pages/Index.ets`）**
   - 现象：在「我的 → 个性化」点击新主题后，页面主色、左侧导航选中条与色板勾选立即更新，但底部 Dock 当前选中页签（如「我的」）仍停留上一套主题色，必须切换一次 Tab 才变色；浅色与深色均复现。
   - 根因：`ProfilePage.setTheme()` 持久化后广播 `COLOR_MODE_EVENT_ID`，`Index.colorEventCallback` 只调用 `refreshColorMode()` 重读明暗档，没有重读主题调色板；`reloadTheme()` 仅挂在 `Tabs.onChange`，所以只切页才更新 Dock 的 `tone.accent`。
   - 修复：`colorEventCallback` 收到广播后同时调用 `reloadTheme()`，持久化完成后立即刷新 `palette`/`tone`，Dock 与页面同帧切换到新主题色。
2. **单屏手机待办卡片元信息溢出 + 勾选圈不跟主题（`pages/TodoPage.ets`）**
   - 现象：单屏 1008×2232 下，待办「提交报名表」同时带截止时间、地点、人名、逾期标记时，单行元信息溢出右边界，「逾期1天」被裁切并与删除/勾选圈相撞；左侧勾选圆圈固定为紫色，森野绿等主题下与页面强调色不一致。
   - 修复：元信息改为 `Flex` 自动换行，删除按钮独立靠右；未完成描边环与完成态实心圆改用 `getThemeAccent()` 跟随当前主题色。
3. **单屏洞察页两列明细卡标题折行（`pages/InsightsPage.ets`）**
   - 现象：窄屏两列卡片里标题与「详情 ›」争抢半宽，`近 30 天活跃度`、`消息时段分布` 被挤成两行。
   - 修复：四张明细卡标题改 14fp + 单行省略，详情文案 11fp + `flexShrink(0)`，热力卡标题精简为「近 30 天活跃」。修复复测中发现热力卡标题误继承纵向 `layoutWeight(1)` 导致卡片拉伸，已移除该属性；紧凑副标题改为「色块越深情报越多」「早5–11·午11–18 / 晚18–5」两行断行，避免单字折行。

## 验证

- 4 套 Node 自测（拆条 44 / 产品一致性 31 / 规则引擎 134 / 全链路 E2E 112）全过。
- `hvigorw assembleHap`：`CompileArkTS`、`PackageHap` 通过；末步 `SignHap` 仍因本机 `build-profile.json5` 明文口令触发 `00303117`，hvigor 整体返回 `BUILD FAILED`，独立 `tools/sign_hap.py` 签名成功（构建日志 `_workspace/.agent-collaboration/reports/build-2.3.6-final4.log`）。
- 最终签名包：`_workspace/dist/WhisperPro-2.3.6-signed.hap`，8,047,281 B，SHA-256 `27E8FDB386746CB65B29A7A317EB921DA78D1ED56431F519502A7768E09B5E37`；`hdc install -r` 输出 `install bundle successfully`。
- 模拟器 2.3.6 安装后复测：在「个性化」连续切换 8 套主题，浅色 / 深色 8×2 矩阵首页与个性化页实拍；修复后个性化页 Dock 选中色立即跟随当前主题（修复前同截图停上一套主题）。
- 三折叠模拟器 `Huawei_TripleFold` 单屏手机（1008×2232）实测：应用锁解锁、首页、事项、洞察、AI 助理、我的、账号页、新手引导、手动导入面板、清空数据 DangerDialog；最终包复拍 `verify_todo_final236.jpeg` 证实待办长元信息完整换行不裁切、勾选圈随森野绿显示绿色；`verify_insights_top_final236.jpeg` / `verify_insights_bottom_final236.jpeg` 证实四张明细卡标题单行、热力图完整显示、副标题断行规整（证据目录 `_workspace/.agent-collaboration/reports/c-2.3.5/phone/`）。
- 三屏平板（3184×2232）实测：我的→关于（含新手引导教程 / 版本号 2.3.6 / 清空所有数据）、平板新手引导、手动导入面板、清空数据 DangerDialog；折叠形态热切换后页面按单屏/三屏重新布局。

## 未验证（NOT VERIFIED）

- 真机运行、真实华为账号 AGC Client ID 登录。
- 手机横屏、平板竖屏、矮窗形态下的主题与二级页面矩阵；InsightDetail 手机端、History/Calendar/InsightDetail 错误态、已登录态账号注销 DangerDialog。