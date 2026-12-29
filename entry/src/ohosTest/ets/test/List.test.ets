/**
 * Hypium 测试入口：注册所有测试套件。
 * DevEco Studio 运行 ohosTest 时从这里开始加载。
 */

import testIntelligenceItem from './IntelligenceItem.test';
import testRuleEngine from './RuleEngineTest.test';
import testRuleClassifierSemantic from './RuleClassifierSemanticTest.test';
import testActionableTask from './ActionableTaskTest.test';
import { describe, afterAll } from '@ohos/hypium';
import { OhosTestState } from '../testability/TestAbility';

export default function testSuite() {
  testIntelligenceItem();
  testRuleEngine();
  // B2（R17-B）：D-009 分层语义回归此前未注册、从不执行，此处补注册
  testRuleClassifierSemantic();
  // 2.3.5 架构 B：分类标签与可执行任务解耦回归
  testActionableTask();
  // B1（R17-B）：注册一个"完成观察者"。它最后注册，因此其 afterAll 在所有套件执行完之后运行，
  // 用于给 TestAbility.onDestroy 提供"用例已全部跑完"的信号，避免正常拆卸误报 -2。
  // 注：顶层的 afterAll 不会被 Hypium 执行，必须放在 describe 内。
  describe('SuiteCompletionWatcher', () => {
    afterAll(() => {
      OhosTestState.allDone = true;
    });
  });
}
