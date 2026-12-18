/**
 * 2.3.0 自测（带断言与退出码）：多消息拆条纯函数 MessageSplitter。
 * 运行：node scripts/selftest/run-message-split-test.mjs
 * 通过：打印 PASS 列表，exit 0；任一断言失败：打印 FAIL 详情，exit 1。
 */
import { splitMessages } from './MessageSplitter.mts';

let passed = 0;
const failures = [];

function assertEqual(name, actual, expected) {
  if (actual === expected) {
    passed++;
  } else {
    failures.push(`${name}: expected=${JSON.stringify(expected)} actual=${JSON.stringify(actual)}`);
  }
}

// A. 方括号时间戳 + 斜杠日期两行 → 2 条
const a = splitMessages('[2026-12-17 10:30:15] 张三：下午三点在三教201开班会\n[2026/12/17 10:30] 李四: 别忘了交课程报告');
assertEqual('A.count', a.length, 2);
assertEqual('A[0].sender', a[0].sender, '张三');
assertEqual('A[0].time', a[0].time, '2026-12-17 10:30:15');
assertEqual('A[0].content', a[0].content, '下午三点在三教201开班会');
assertEqual('A[1].sender', a[1].sender, '李四');
assertEqual('A[1].time', a[1].time, '2026/12/17 10:30');
assertEqual('A[1].content', a[1].content, '别忘了交课程报告');

// B. 句首无括号时间戳 → 1 条
const b = splitMessages('2026-12-17 10:30 王五：明天上午九点前提交报名表');
assertEqual('B.count', b.length, 1);
assertEqual('B[0].sender', b[0].sender, '王五');
assertEqual('B[0].content', b[0].content, '明天上午九点前提交报名表');

// C. 「姓名 时间」整行头 + 下一行内容 → 1 条
const c = splitMessages('张三 10:30\n下午三点在三教201开班会');
assertEqual('C.count', c.length, 1);
assertEqual('C[0].sender', c[0].sender, '张三');
assertEqual('C[0].time', c[0].time, '10:30');
assertEqual('C[0].content', c[0].content, '下午三点在三教201开班会');

// D. 纯多行每行一条 → 3 条
const d = splitMessages('交报告\n预习第三章\n准备答辩');
assertEqual('D.count', d.length, 3);
assertEqual('D[0].content', d[0].content, '交报告');
assertEqual('D[1].content', d[1].content, '预习第三章');
assertEqual('D[2].content', d[2].content, '准备答辩');

// E. 序号 / 复选框 / 分隔线 → 4 条且序号被剥离
const e = splitMessages('1. 提交课程报告\n① 准备答辩\n- [ ] 确认教室\n-------------------\n* 提交报名表');
assertEqual('E.count', e.length, 4);
assertEqual('E[0].content', e[0].content, '提交课程报告');
assertEqual('E[1].content', e[1].content, '准备答辩');
assertEqual('E[2].content', e[2].content, '确认教室');
assertEqual('E[3].content', e[3].content, '提交报名表');

// F. 回归：单条普通句不得被误拆
const f = splitMessages('明天下午3点在三教201开班会');
assertEqual('F.count', f.length, 1);
assertEqual('F[0].content', f[0].content, '明天下午3点在三教201开班会');
assertEqual('F[0].sender', f[0].sender, '');

// G. 停用词行（注意/通知）不当作发送者，张三：才是头部
const g = splitMessages('注意：明天开会\n通知：答辩 PPT 周三前交\n张三：开完班会记得打卡');
assertEqual('G.count', g.length, 3);
assertEqual('G[0].sender', g[0].sender, '');
assertEqual('G[2].sender', g[2].sender, '张三');

// H. 有头部时后续非头部行为续行；分隔线后出现新头部
const h = splitMessages('老师 09:00\n第一条\n第二条\n-----\n张三：收到');
assertEqual('H.count', h.length, 2);
assertEqual('H[0].sender', h[0].sender, '老师');
assertEqual('H[0].time', h[0].time, '09:00');
assertEqual('H[0].content', h[0].content, '第一条\n第二条');
assertEqual('H[1].sender', h[1].sender, '张三');
assertEqual('H[1].content', h[1].content, '收到');

// I. 上限 50 条：超出合并到第 50 条，不静默丢正文
const manyLines = [];
for (let i = 1; i <= 60; i++) {
  manyLines.push('第' + i + '条事项');
}
const i = splitMessages(manyLines.join('\n'));
assertEqual('I.count', i.length, 50);
assertEqual('I.lastContains60', i[49].content.indexOf('第60条事项') >= 0, true);

// J. CRLF / BOM 归一化
const j = splitMessages('\uFEFF张三：你好\r\n李四：在吗');
assertEqual('J.count', j.length, 2);
assertEqual('J[0].sender', j[0].sender, '张三');
assertEqual('J[0].content', j[0].content, '你好');
assertEqual('J[1].content', j[1].content, '在吗');

// K. 空行丢弃
const k = splitMessages('第一条\n\n第二条');
assertEqual('K.count', k.length, 2);
assertEqual('K[0].content', k[0].content, '第一条');
assertEqual('K[1].content', k[1].content, '第二条');

console.log(`PASS ${passed} assertions`);
if (failures.length > 0) {
  console.error(`FAIL ${failures.length} assertions:`);
  for (const fmsg of failures) {
    console.error('  - ' + fmsg);
  }
  process.exit(1);
}
console.log('ALL ASSERTIONS PASSED');
process.exit(0);