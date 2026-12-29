# CHANGELOG 2.3.8（2300008）

> 类型：E 阶段功能修复（历史流水查询范围 + 跨天时间展示）
> 基线：2.3.7（2300007，提交 `10ed4e0`）
> 证据：三折叠模拟器 `Huawei_TripleFold` 单屏 1008×2232 实拍与数据库核对（`_workspace/.agent-collaboration/reports/e-2.3.8/`）

## 修复

1. **「历史流水」只显示今日数据，往日记录全部看不到（`database/IntelligenceDao.ets`、`pages/History.ets`）**
   - 现象：12-27 / 12-28 已有的 6 条旧提炼记录在 12-30 打开「事项 → 历史流水」时全部消失，页面还提示「今天还没有提炼记录」；实际数据一直在本地库里。
   - 根因：`History.ets` 的 `loadData()` 调用了首页口径的 `IntelligenceDao.getTodaySummary()`，SQL 带 `timestamp >= 今天 0 点`，把今天以前的记录过滤掉了；页面名为「历史流水」却只查今日。
   - 修复：新增 `IntelligenceDao.getHistory()`，按当前 `owner_account_id` 查询全部非 `IGNORE` 记录（`MENTION_ME / TODO / IMPORTANT / OTHER`），排序 `priority DESC, timestamp DESC`，上限 200 条；`History.ets` 改调 `getHistory()`；空态文案由「今天还没有提炼记录」改为「还没有提炼记录」。
2. **跨天记录时间只显示“时:分”，无法区分日期（`pages/History.ets`）**
   - 现象：历史条目此前统一用 `DateUtils.formatTime()`，12-27 的记录也只显示 `12:41`，多条旧记录看起来像同一天。
   - 修复：`HistoryCard` 增加 `formatWhen()`：当天记录仍显示 `HH:mm`，非当天记录显示 `MM-DD HH:mm`（如 `12-29 23:45`）。

## 验证

- 4 套 Node 自测全过：拆条 PASS 44、规则引擎 PASS 134、全链路 E2E PASS 112、产品一致性 PASS 31（均为 2.3.8 构建前重跑，rc=0）。
- 2.3.8 构建：首次 `PackageHap` 因 Windows 页面文件不足（`os::commit_memory ... error=1455 页面文件太小`）失败；设置 `JAVA_TOOL_OPTIONS='-XX:InitialHeapSize=134217728 -Xmx268435456'` 重试后 `CompileArkTS`、`PackageHap`、`PackingCheck` 通过；末步 `SignHap` 仍因本机 `build-profile.json5` 明文口令触发已知 `00303117`，独立 `tools/sign_hap.py` 输出 `SIGN OK`（日志 `_workspace/.agent-collaboration/reports/build-2.3.8-final.log`）。
- 最终签名包：`_workspace/dist/WhisperPro-2.3.8-signed.hap`，8,056,120 B，SHA-256 `042C7192C2EC7DC87F31745CE2A30030ECEEA91504F51D401F18A4FEDF52C235`；`hdc install -r` 输出 `install bundle successfully`；`bm dump -n com.notification.intelligence.pro` 核对目标包 `versionCode: 2300008`、`versionName: "2.3.8"`、`minCompatibleVersionCode: 2300008`。
- E 阶段「日历新建日程保存」实测（2.3.7 → 2.3.8 保留数据）：
  - 2.3.7 上打开「事项 → 日历 → 12 月 30 日 → ＋ 新建」，填写标题 `CalendarE2E`，点保存后弹层关闭，日程列表由「1 项」变为「2 项」，出现 `CalendarE2E / 09:00`（`e-2.3.8/new_event_panel.jpeg`、`after_save.jpeg`）。
  - 拉取数据库合并 WAL 核对新增行：`id=8`、`notification_id=0`、`category='TODO'`、`summary='CalendarE2E'`、`action_item='CalendarE2E'`、`has_action=1`、`due_time='2026-12-30T09:00'`、`app_name='日历'`、`owner_account_id='guest'`（副本 `e-2.3.8/cal_check.db*`）。结论：日历新建日程的落库链路原本已可用，本轮无需改代码，补齐了此前缺失的运行态验证。
  - 覆盖安装 2.3.8 后，`CalendarE2E` 记录仍在历史流水与数据库中，见下条。
- 2.3.8 模拟器单屏竖屏实拍与控件核对：
  - 安装后启动进入应用锁，输入 PIN 解锁回首页；进入「事项 → 历史流水」加载出全部记录，首屏可见 `CalendarE2E`（当天 `00:53`）、`提交测试报告`（`12-29 23:45`）、`提交实验报告`（`12-27 13:07`）等（`e-2.3.8/history_238.jpeg`、`history_238.json`）。
  - 滚动到底部显示「已显示 8 / 8 条」（`e-2.3.8/history_238_bottom.jpeg`、`history_238_bottom.json`），旧数据不再被过滤。
- 真机连接检查：`hdc list targets` 仅返回 `127.0.0.1:5555`（模拟器），当前无物理设备接入，真机验收无法执行。

## 未验证（NOT VERIFIED）

- 真机运行（应用锁、通知监听、待办提醒、2.3.8 修复项均未在真机复测）；华为账号真实 AGC Client ID 登录。
- 双屏折叠态 / 平板竖屏 / 矮窗形态下的历史流水与日历；InsightDetail / History / Calendar 错误态；其余 6 套主题与深色档矩阵。
- 历史流水 200 条上限之外的超长历史数据；跨年记录的年份展示（当前格式只显示月-日 时:分）。
- 日历新建日程跳详情页、系统日历提醒授权与提醒触发的真机链路。