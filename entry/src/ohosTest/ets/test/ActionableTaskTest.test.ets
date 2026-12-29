/**
 * 2.3.5 架构 B 回归：分类标签与可执行任务解耦（detectActionableTask / has_action 判定口径）。
 * 不改 D-009 既有语义断言，只新增可执行任务判定、时间/地点与标题抽取的独立测试。
 */
import { describe, it, expect, TestType } from '@ohos/hypium';
import { IntelligenceCategory } from '../../../main/ets/models/IntelligenceItem';
import {
  detectActionableTask, extractDueTime, extractLocation
} from '../../../main/ets/ai/RuleClassifier';
import {
  refineTitle, refineSummary, extractActionPhrase
} from '../../../main/ets/ai/SmartRefiner';

export default function testActionableTask() {
  describe('ActionableTaskDecoupling', () => {
    it('actionable true: mention/important/other categories all allowed', TestType.FUNCTION, () => {
      expect(detectActionableTask('@我 请注意明天交报告')).assertTrue();
      expect(detectActionableTask('@所有人 明天下午3点开会', '2026-11-08T15:00:00')).assertTrue();
      expect(detectActionableTask('明天下午3点前交实验报告', '2026-11-08T15:00:00')).assertTrue();
      expect(detectActionableTask('请交文件')).assertTrue();
      expect(detectActionableTask('重要通知：请大家提交报告')).assertTrue();
      expect(detectActionableTask('下周三下午16:00截止报名', '2026-11-11T16:00:00')).assertTrue();
      expect(detectActionableTask('明晚7点半开班会')).assertTrue();
    });

    it('actionable false: announcement / recall / nominal / negated / rant', TestType.FUNCTION, () => {
      expect(detectActionableTask('重要通知：本季度报告下周一截止', '2026-11-09T23:59:59')).assertFalse();
      expect(detectActionableTask('我记得明天开会')).assertFalse();
      expect(detectActionableTask('会议安排已发布')).assertFalse();
      expect(detectActionableTask('请查收附件中的提交材料')).assertFalse();
      expect(detectActionableTask('不要提交报告')).assertFalse();
      expect(detectActionableTask('今天要写好多代码，烦死了')).assertFalse();
    });

    it('dueTime: HH:mm / 两 / 今晚明晚 / 半小时', TestType.FUNCTION, () => {
      const base: number = new Date(2026, 10, 7, 10, 0, 0).getTime();
      expect(extractDueTime('明天下午16:00前提交', base)).assertEqual('2026-11-08T16:00:00');
      expect(extractDueTime('明天上午9:30开会', base)).assertEqual('2026-11-08T09:30:00');
      expect(extractDueTime('明天下午两点开会', base)).assertEqual('2026-11-08T14:00:00');
      expect(extractDueTime('明晚7点半开班会', base)).assertEqual('2026-11-08T19:30:00');
      expect(extractDueTime('今晚8点前交作业', base)).assertEqual('2026-11-07T20:00:00');
    });

    it('location: no greedy swallow', TestType.FUNCTION, () => {
      expect(extractLocation('明天下午3点前在A302提交期末实验报告')).assertEqual('A302');
      expect(extractLocation('九点在图书馆三楼会议室开会')).assertEqual('图书馆三楼会议室');
      expect(extractLocation('提交期末实验报告初稿到学院办公室')).assertEqual('学院办公室');
      expect(extractLocation('地点在学院办公室交材料')).assertEqual('学院办公室');
    });

    it('title/action phrase: object-fronted and normal order', TestType.FUNCTION, () => {
      expect(extractActionPhrase('提交报名表')).assertEqual('提交报名表');
      expect(extractActionPhrase('报名表提交')).assertEqual('提交报名表');
      expect(extractActionPhrase('提交')).assertEqual('提交');
      expect(extractActionPhrase('整理发到群里接龙')).assertEqual('整理发到群里接龙');
      const title: string = refineTitle('明天下午3点前交实验报告', IntelligenceCategory.OTHER, '2026-11-08T15:00:00', '');
      expect(title).assertEqual('交实验报告');
    });

    it('summary: fallback person must not short-circuit to a bare name', TestType.FUNCTION, () => {
      const summary: string = refineSummary('本月报告已发布', IntelligenceCategory.OTHER, '', '', '李四', []);
      expect(summary.length > 0).assertTrue();
      expect(summary === '李四').assertFalse();
    });
  });
}