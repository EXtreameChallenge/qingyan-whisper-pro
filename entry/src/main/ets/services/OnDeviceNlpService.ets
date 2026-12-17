/**
 * OnDeviceNlpService —— 端侧 Natural Language Kit 增强层
 * (TASK-COMP-TECH-ENHANCE-001)
 *
 * 定位：不替换云端大模型，也不改写规则引擎的判定结果。
 * 在 AI 提炼链路中增加一层「数据不出设备」的本地实体识别：
 *   - textProcessing.getEntity()  识别时间 / 人名 / 地点 / 电话等实体
 *   - textProcessing.getWordSegment() 本地分词与词性
 * 结果用于 (1) 隐私敏感实体的本地校验日志；(2) 规则解析不出截止时间时，
 * 用端侧识别到的时间实体做一次补充解析（仅在兜底为空时生效）。
 *
 * SDK 依据（本机 SDK 26.0.0.23，HMS 侧）：
 *   hms/ets/kits/@kit.NaturalLanguageKit.d.ts  -> export { textProcessing, EntityType }
 *   hms/ets/api/@hms.ai.nlp.textProcessing.d.ts -> init/getEntity/getWordSegment/release
 * 注意：任务书所写 createEntityRecognizer 在本 SDK 不存在，真实接口为 textProcessing.getEntity。
 */
import { textProcessing, EntityType } from '@kit.NaturalLanguageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0007;
const TAG = 'OnDeviceNlpService';

export interface NlpEntity {
  text: string;
  type: string;
  charOffset: number;
  jsonObject: string;
}

export interface NlpAnalysis {
  /** 端侧能力是否真实可用（init 成功且调用未抛错） */
  available: boolean;
  input: string;
  entities: NlpEntity[];
  words: string[];
  elapsedMs: number;
  /** 不可用时记录原因，便于如实标注 NOT VERIFIED */
  reason: string;
}

const SAMPLE_TEXT: string = '明天下午3点找张三开会';

export class OnDeviceNlpService {
  private static instance: OnDeviceNlpService | null = null;

  private ready: boolean = false;
  private initAttempted: boolean = false;
  private unavailableReason: string = '';

  static getInstance(): OnDeviceNlpService {
    if (OnDeviceNlpService.instance === null) {
      OnDeviceNlpService.instance = new OnDeviceNlpService();
    }
    return OnDeviceNlpService.instance;
  }

  /** 端侧 NLP 引擎按需初始化；失败只降级，绝不影响业务主链路 */
  async ensureReady(): Promise<boolean> {
    if (this.ready) {
      return true;
    }
    if (this.initAttempted) {
      return false;
    }
    this.initAttempted = true;
    try {
      this.ready = await textProcessing.init();
      if (!this.ready) {
        this.unavailableReason = 'textProcessing.init() returned false';
      }
      hilog.info(DOMAIN, TAG, 'On-device NLP init result: %{public}s', String(this.ready));
    } catch (error) {
      this.ready = false;
      this.unavailableReason = String(error);
      hilog.warn(DOMAIN, TAG, 'On-device NLP unavailable: %{public}s', this.unavailableReason);
    }
    return this.ready;
  }

  /** 端侧实体识别 + 分词，全部在本地完成，不上云 */
  async analyze(input: string): Promise<NlpAnalysis> {
    const start: number = Date.now();
    const empty: NlpAnalysis = {
      available: false,
      input: input,
      entities: [],
      words: [],
      elapsedMs: 0,
      reason: this.unavailableReason.length > 0 ? this.unavailableReason : 'not initialized'
    };
    if (input.length === 0 || !(await this.ensureReady())) {
      empty.elapsedMs = Date.now() - start;
      return empty;
    }
    try {
      // R3 §5.1：在 DATETIME/NAME/LOCATION/PHONE_NO 基础上补 EMAIL/URL；
      // 端侧能力不可用或单类识别失败时，外层 analyze 仍按 available 降级，不影响规则主链路。
      const config: textProcessing.EntityConfig = {
        entityTypes: [EntityType.DATETIME, EntityType.NAME, EntityType.LOCATION,
          EntityType.PHONE_NO, EntityType.EMAIL, EntityType.URL]
      };
      const rawEntities = await textProcessing.getEntity(input, config);
      const entities: NlpEntity[] = rawEntities.map((item: textProcessing.Entity): NlpEntity => ({
        text: item.text,
        type: String(item.type),
        charOffset: item.charOffset,
        jsonObject: item.jsonObject
      }));
      const segments = await textProcessing.getWordSegment(input);
      const words: string[] = segments.map((seg: textProcessing.WordSegment): string => seg.word);
      hilog.info(DOMAIN, TAG,
        'On-device NLP input=%{public}s entities=%{public}s words=%{public}s',
        input, JSON.stringify(entities), JSON.stringify(words));
      return {
        available: true,
        input: input,
        entities: entities,
        words: words,
        elapsedMs: Date.now() - start,
        reason: ''
      };
    } catch (error) {
      const reason = String(error);
      hilog.warn(DOMAIN, TAG, 'On-device NLP analyze failed: %{public}s', reason);
      empty.reason = reason;
      empty.elapsedMs = Date.now() - start;
      return empty;
    }
  }

  /**
   * 启动时自检：用固定样例产出一组稳定的输入 / 输出日志，
   * 供验收证明端侧实体识别是否真实运行（不依赖用户操作）。
   */
  async selfTest(): Promise<NlpAnalysis> {
    const result = await this.analyze(SAMPLE_TEXT);
    hilog.info(DOMAIN, TAG,
      'SELFTEST input=%{public}s available=%{public}s entities=%{public}s reason=%{public}s elapsedMs=%{public}d',
      SAMPLE_TEXT, String(result.available), JSON.stringify(result.entities),
      result.reason, result.elapsedMs);
    return result;
  }

  isAvailable(): boolean {
    return this.ready;
  }
}
