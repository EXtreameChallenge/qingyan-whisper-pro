import { insightIntent } from '@kit.IntentsKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0006;
const TAG = 'InsightShareService';
/** 意图名：与小艺开放平台登记保持一致；未登记时 shareIntent 返回 1000101101（降级只记日志） */
const INTENT_NAME: string = 'RecordIntelligence';
const INTENT_VERSION: string = '1.0.0';
const ENTITY_NAME: string = 'IntelligenceItem';

/** 待上报给小艺建议的情报条目摘要（不含原文敏感内容） */
export interface InsightSharePayload {
  /** 条目本地唯一 ID */
  id: number;
  /** 条目摘要，作为意图实体展示名 */
  summary: string;
  /** 分类（待办 / 情报 / @我 等） */
  category: string;
  /** 截止时间（YYYY-MM-DDTHH:mm），可为空串 */
  dueTime: string;
}

/**
 * 小艺建议意图共享（IntentsKit）。
 *
 * 边界（2.3.0 收口 R4 口径，与独立审查 R4 结论一致）：
 * 1. 平台登记边界：意图共享分发到小艺建议/搜索/事件提醒，需要在华为意图框架平台完成
 *    意图注册与联调（需 AGC 开发者身份、签名一致、平台配置）。本项目为个人开发者本地
 *    自用构建，**不做平台登记**，也不伪造 `insight_intent.json` 声明文件；
 *    因此线上「小艺建议展示」效果 **NOT VERIFIED**，不作为交付承诺。
 * 2. 端侧 `shareIntent` 可调用；平台未登记时系统返回错误码（如 1000101101），
 *    全程 try/catch：失败只记 hilog 一次，静默降级，不返回错误、不阻断入库/提炼主链路。
 * 3. 实体里只放摘要/分类/时间/本地 id，不塞消息原文。
 */
export class InsightShareService {
  private static instance: InsightShareService | null = null;

  private constructor() {}

  static getInstance(): InsightShareService {
    if (InsightShareService.instance === null) {
      InsightShareService.instance = new InsightShareService();
    }
    return InsightShareService.instance;
  }

  /**
   * 上报一条已入库/已提炼的情报意图。
   * @param context 页面 UIAbilityContext（shareIntent 接收 BaseContext，兼容传入）
   * @param payload 条目摘要信息
   */
  shareRecord(context: common.UIAbilityContext, payload: InsightSharePayload): void {
    try {
      const identifier: string = payload.id.toString();
      const actionInfo: insightIntent.IntentActionInfo = {
        actionMode: 'EXECUTED'
      };
      const entityInfo: insightIntent.IntentEntityInfo = {
        entityId: identifier,
        entityName: ENTITY_NAME,
        displayName: payload.summary,
        category: payload.category,
        dueTime: payload.dueTime
      };
      const intent: insightIntent.InsightIntent = {
        intentName: INTENT_NAME,
        intentVersion: INTENT_VERSION,
        identifier: identifier,
        intentActionInfo: actionInfo,
        intentEntityInfo: entityInfo
      };
      insightIntent.shareIntent(context, [intent])
        .then((): void => {
          hilog.info(DOMAIN, TAG, 'shareIntent ok id=%{public}s', identifier);
        })
        .catch((error: BusinessError): void => {
          hilog.warn(DOMAIN, TAG, 'shareIntent rejected code=%{public}d msg=%{public}s',
            error.code, error.message);
        });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'shareRecord failed: %{public}s', String(error));
    }
  }
}
