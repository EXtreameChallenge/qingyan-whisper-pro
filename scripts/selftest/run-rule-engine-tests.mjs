#!/usr/bin/env node
/**
 * 无设备回归：原样加载 ohosTest 下两份规则引擎测试（128 条），
 * 用最小 hypium 桩在 Node 中执行生产 RuleClassifier.ets（不复制规则副本）。
 *
 * 用法：node scripts/selftest/run-rule-engine-tests.mjs
 * 退出码：0 = 全部断言通过；1 = 有失败或运行异常。
 */
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(fileURLToPath(new URL('../..', import.meta.url)));
const SRC = join(ROOT, 'entry', 'src', 'main', 'ets');
const TESTS = join(ROOT, 'entry', 'src', 'ohosTest', 'ets', 'test');
const tmp = mkdtempSync(join(tmpdir(), 'wp-rule-tests-'));

function rewriteImports(code) {
  return code
    .replaceAll("'@ohos/hypium'", "'./hypium-stub.mts'")
    .replaceAll("'../../../main/ets/models/IntelligenceItem'", "'./IntelligenceItem.mts'")
    .replaceAll("'../../../main/ets/ai/RuleClassifier'", "'./RuleClassifier.mts'")
    .replaceAll("'../../../main/ets/ai/SmartRefiner'", "'./SmartRefiner.mts'")
    // 新增测试文件的具名导出路径（生产模块与测试文件同目录化后无相对差异）
    .replaceAll("'./RuleClassifier.mts'", "'./RuleClassifier.mts'")
    // Node ESM 在运行期校验具名导出：interface 必须用 import type 单独引入
    .replace(
      "import { classifyByRules, extractActionItem, extractDueTime, extractTodoDetails, TodoExtractionResult } from './RuleClassifier.mts';",
      "import { classifyByRules, extractActionItem, extractDueTime, extractTodoDetails } from './RuleClassifier.mts';\nimport type { TodoExtractionResult } from './RuleClassifier.mts';"
    );
}

try {
  // 1) 只抽枚举给 Node 用（模型类含 @ObservedV2/@Trace 装饰器，Node 不解析装饰器）
  const model = readFileSync(join(SRC, 'models', 'IntelligenceItem.ets'), 'utf8');
  const enumMatch = model.match(/export enum IntelligenceCategory\s*\{[\s\S]*?\n\}/);
  if (!enumMatch) {
    throw new Error('未能从 IntelligenceItem.ets 抽取 IntelligenceCategory 枚举');
  }
  writeFileSync(join(tmp, 'IntelligenceItem.mts'), enumMatch[0] + '\n');

  // 2) 生产规则引擎与精炼器（新增 ActionableTaskTest 会用到）
  const rule = readFileSync(join(SRC, 'ai', 'RuleClassifier.ets'), 'utf8')
    .replaceAll("'../models/IntelligenceItem'", "'./IntelligenceItem.mts'");
  writeFileSync(join(tmp, 'RuleClassifier.mts'), rule);
  writeFileSync(join(tmp, 'EntityExtractor.mts'), readFileSync(join(SRC, 'ai', 'EntityExtractor.ets'), 'utf8'));
  const refiner = readFileSync(join(SRC, 'ai', 'SmartRefiner.ets'), 'utf8')
    .replaceAll("'../models/IntelligenceItem'", "'./IntelligenceItem.mts'")
    .replace("import { EntityItem } from './EntityExtractor';", "import type { EntityItem } from './EntityExtractor.mts';")
    .replaceAll("'./EntityExtractor'", "'./EntityExtractor.mts'");
  writeFileSync(join(tmp, 'SmartRefiner.mts'), refiner);

  // 3) hypium 最小桩
  writeFileSync(join(tmp, 'hypium-stub.mts'), `
export const TestType = { FUNCTION: 0 };
let passed = 0;
const failures: string[] = [];
export function describe(_name: string, fn: () => void): void { fn(); }
export function it(name: string, _type: number, fn: () => void): void {
  try {
    fn();
    passed++;
  } catch (e) {
    failures.push(name + ' -> ' + String((e as Error).message || e));
  }
}
export function expect(actual: any): any {
  return {
    assertEqual(expected: any, msg?: string): void {
      if (actual !== expected) {
        throw new Error('expected ' + JSON.stringify(expected) + ', got ' + JSON.stringify(actual) + (msg ? ' (' + msg + ')' : ''));
      }
    },
    assertTrue(msg?: string): void {
      if (actual !== true) {
        throw new Error('expected true, got ' + JSON.stringify(actual) + (msg ? ' (' + msg + ')' : ''));
      }
    },
    assertFalse(msg?: string): void {
      if (actual !== false) {
        throw new Error('expected false, got ' + JSON.stringify(actual) + (msg ? ' (' + msg + ')' : ''));
      }
    }
  };
}
export function getSummary(): string {
  return 'PASS ' + passed + ' assertions' + (failures.length > 0 ? '\\nFAIL ' + failures.length + ':\\n' + failures.join('\\n') : '');
}
export function hasFailures(): boolean { return failures.length > 0; }
`);

  // 4) 两份测试原样拷贝，只改 import 路径
  writeFileSync(
    join(tmp, 'RuleClassifierSemanticTest.test.mts'),
    rewriteImports(readFileSync(join(TESTS, 'RuleClassifierSemanticTest.test.ets'), 'utf8'))
  );
  writeFileSync(
    join(tmp, 'RuleEngineTest.test.mts'),
    rewriteImports(readFileSync(join(TESTS, 'RuleEngineTest.test.ets'), 'utf8'))
  );
  writeFileSync(
    join(tmp, 'ActionableTaskTest.test.mts'),
    rewriteImports(readFileSync(join(TESTS, 'ActionableTaskTest.test.ets'), 'utf8'))
  );

  // 5) 入口
  writeFileSync(join(tmp, 'runner.mts'), `
import testRuleClassifierSemantic from './RuleClassifierSemanticTest.test.mts';
import testRuleEngine from './RuleEngineTest.test.mts';
import testActionableTask from './ActionableTaskTest.test.mts';
import { getSummary, hasFailures } from './hypium-stub.mts';
testRuleClassifierSemantic();
testRuleEngine();
testActionableTask();
console.log(getSummary());
if (hasFailures()) process.exit(1);
`);

  const result = spawnSync(
    process.execPath,
    ['--experimental-transform-types', '--no-warnings', join(tmp, 'runner.mts')],
    { encoding: 'utf8' }
  );
  process.stdout.write(result.stdout || '');
  process.stderr.write(result.stderr || '');
  process.exitCode = result.status === 0 ? 0 : 1;
} finally {
  rmSync(tmp, { recursive: true, force: true });
}
