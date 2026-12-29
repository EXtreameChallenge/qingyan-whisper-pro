/**
 * 2.3.2 产品口径与可访问性自测（无外部依赖）。
 * 运行：node scripts/selftest/run-product-consistency-test.mjs
 * 覆盖：
 *  A. 普通应用不可用的“系统通知自动收录”必须如实标为未提供，且不得声明受限权限；
 *  B. 通知权限检测不得再依赖从未写入的 notification_listener_granted 本地标记；
 *  C. 浅色模式三级文字与关键语义色在常见底色上达到 WCAG AA 4.5:1；
 *  D. 应用锁在无生物识别且未设密码时不得先开启再提示，必须先拦截；
 *  E. README 不再承诺系统通知监听 / 通知使用权。
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');

let passed = 0;
const failures = [];
function check(name, cond, detail = '') {
  if (cond) {
    passed++;
  } else {
    failures.push(detail ? `${name}: ${detail}` : name);
  }
}

// A. TriggerMethods：通知自动收录如实标注未提供；其余 7 项仍为已提供
const triggers = read('entry/src/main/ets/constants/TriggerMethods.ets');
const notifBlock = triggers.slice(triggers.indexOf("id: 'notification'"), triggers.indexOf("id: 'share'"));
check('A.notification-inactive', /active:\s*false/.test(notifBlock), 'notification 触发方式必须 active:false');
check('A.notification-no-false-promise', !/系统设置的通知使用权/.test(notifBlock), '不应再引导用户去开通知使用权');
check('A.active-count-7', (triggers.match(/active:\s*true/g) || []).length === 7,
  `active:true 数量应为 7，实际 ${(triggers.match(/active:\s*true/g) || []).length}`);

// B. 权限声明与检测
const moduleJson = read('entry/src/main/module.json5');
check('B.no-restricted-subscribe-permission', !/SUBSCRIBE_NOTIFICATION/.test(moduleJson.replace(/\/\/[^\n]*/g, '')),
  '不得声明受限权限 ohos.permission.SUBSCRIBE_NOTIFICATION');
const settings = read('entry/src/main/ets/utils/SettingsService.ets');
check('B.no-dead-listener-flag', !/listenerGranted/.test(settings) && !/notification_listener_granted/.test(settings),
  'isNotificationPermissionGranted 不应依赖永不写入的监听标记');

// C. 对比度
const colorJson = JSON.parse(read('entry/src/main/resources/base/element/color.json'));
const color = (name) => colorJson.color.find((c) => c.name === name)?.value;
function luminance(hex) {
  const rgb = hex.replace('#', '').match(/\w\w/g).slice(0, 3).map((x) => parseInt(x, 16) / 255)
    .map((v) => (v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)));
  return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
}
function contrast(a, b) {
  let x = luminance(a);
  let y = luminance(b);
  if (x < y) [x, y] = [y, x];
  return (x + 0.05) / (y + 0.05);
}
for (const bg of ['#FFFFFF', '#FAF8FC', '#F3EFF8', '#F1E8F8', '#FFF6D9']) {
  const ratio = contrast(color('color_text_tertiary'), bg);
  check(`C.tertiary-on-${bg}`, ratio >= 4.5, `contrast=${ratio.toFixed(2)}`);
}
const due = contrast(color('color_due_soon'), '#FFFFFF');
check('C.due-soon-on-white', due >= 4.5, `contrast=${due.toFixed(2)}`);
const overdue = contrast(color('color_overdue'), '#FFFFFF');
check('C.overdue-on-white', overdue >= 4.5, `contrast=${overdue.toFixed(2)}`);

// D. 应用锁：无生物识别且未设密码时必须先拦截，不得先打开开关
const profile = read('entry/src/main/ets/pages/ProfilePage.ets');
const toggleIdx = profile.indexOf('Toggle({ type: ToggleType.Switch, isOn: this.appLock })');
const onChangeBlock = profile.slice(toggleIdx, profile.indexOf('this.divider()', toggleIdx));
const guardIdx = onChangeBlock.indexOf('!hasBio && !hasPwd');
const enableIdx = onChangeBlock.indexOf('this.agentPref.setAppLock(true)');
check('D.lock-guards-before-enable', guardIdx >= 0 && enableIdx > guardIdx,
  '必须先校验 !hasBio && !hasPwd，再 setAppLock(true)');
check('D.lock-reverts-on-reject', /this\.agentPref\.setAppLock\(false\)/.test(onChangeBlock.slice(guardIdx, enableIdx + 60)),
  '拒绝开启时必须把开关与持久化状态回退为 false');

// E. README 口径
const readme = read('README.md');
check('E.readme-no-subscription-listener', !/通过通知订阅监听读取通知/.test(readme));
check('E.readme-no-notification-access-grant', !/首次启动按引导授予\*\*通知使用权\*\*/.test(readme));
check('E.readme-honest-restriction', /SUBSCRIBE_NOTIFICATION/.test(readme) && /不提供后台自动监听/.test(readme));

// F. V7 本地 RAG 口径校验：文案统一「本地检索 / 本地规则整理」，不称大模型；代理提醒 1700002 给出日历/ICS 替代
const chat = read('entry/src/main/ets/pages/ChatPage.ets');
check('F.chat-no-llm-promise', !/再让大模型组织回答/.test(chat) && !/正在调用大模型生成回答/.test(chat),
  'ChatPage 不得再宣称调用大模型');
check('F.chat-local-only-copy',
  /本地检索/.test(chat) && /本地规则/.test(chat) && /正在本地整理回答/.test(chat)
    && !/云端 AI 生成/.test(chat) && !/开启云端 AI/.test(chat),
  'ChatPage 应统一「本地检索 / 本地规则整理」口径，不称大模型或云端 AI');
const reminder = read('entry/src/main/ets/services/ReminderService.ets');
check('F.reminder-1700002-fallback', /1700002/.test(reminder) && /加入日历/.test(reminder) && /导出 \.ics/.test(reminder),
  '1700002 必须给出加入日历/导出 .ics 的可执行替代提示');
check('F.reminder-1700001-copy', /通知未开启，请先允许 Whisper Pro 发送通知/.test(reminder),
  '1700001 应明确提示开启通知');
check('F.readme-reminder-quota-note', /1700002/.test(readme) && /代理提醒额度/.test(readme),
  'README 应说明代理提醒额度限制及替代路径');

// G. 2.3.3 前端设计体系收口
const appButton = read('entry/src/main/ets/components/AppButton.ets');
check('G.appbutton-horizontal-padding', /\.padding\(\{\s*left:\s*18,\s*right:\s*18\s*\}\)/.test(appButton),
  'AppButton wrapContent 必须有水平内边距');
const accountPage = read('entry/src/main/ets/pages/AccountPage.ets');
check('G.account-single-header', !/Row\(\)\.width\('100%'\)\.height\(68\)/.test(accountPage) && !/fontSize\(30\)/.test(accountPage),
  'AccountPage 不得再出现自定义 68vp 占位与大号重复标题');
check('G.account-max-width', /maxWidth:\s*640/.test(accountPage), 'AccountPage 内容应限制最大宽度');
const lockPwdPage = read('entry/src/main/ets/pages/AppLockPassword.ets');
check('G.lockpwd-no-duplicate-title', !/Text\('应用锁密码'\)/.test(lockPwdPage) && /maxWidth:\s*560/.test(lockPwdPage),
  'AppLockPassword 不得重复页内标题且内容应收束');
const onboarding = read('entry/src/main/ets/pages/OnboardingPage.ets');
check('G.onboarding-symbolgyph', /SymbolGlyph\(item\.icon\)/.test(onboarding) && !/emoji:/.test(onboarding),
  'Onboarding 必须使用 SymbolGlyph 而非 Emoji');
const indexPage = read('entry/src/main/ets/pages/Index.ets');
check('G.lock-overlay-max-width', /maxWidth:\s*360/.test(indexPage), '应用锁遮罩卡片应限制最大宽度 360vp');
check('G.index-no-emoji-ui', !/🎤|🧭|☑|☐|📰/.test(indexPage), 'Index 新功能 UI 不得残留 Emoji 图标');
const todoRemind = read('entry/src/main/ets/components/TodoRemindBar.ets');
check('G.todo-remind-grid', /layoutWeight\(1\)/.test(todoRemind) && /fullWidth:\s*true/.test(todoRemind),
  'TodoRemindBar 应使用等宽 2×2 按钮布局');
const profilePage = read('entry/src/main/ets/pages/ProfilePage.ets');
check('G.profile-no-glyph-check', !/Text\(this\.paletteId === preset\.id \? '✓' : ''\)/.test(profilePage),
  '主题选中态应使用 SymbolGlyph 而非 ✓ 文本');

if (failures.length > 0) {
  console.error(`FAIL ${failures.length} 项，PASS ${passed} 项`);
  for (const f of failures) console.error(' - ' + f);
  process.exit(1);
}
console.log(`PASS ${passed} assertions (product consistency + accessibility)`);