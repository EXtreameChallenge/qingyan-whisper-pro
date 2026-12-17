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
 * 边界：
 * 1. 端侧 `shareIntent` 接口可离线调用；分发到小艺建议/搜索/事件提醒的效果，
 *    以及平台登记、账号环境，NOT VERIFIED（见交付报告）。
 * 2. 全程 try/catch：上报失败只记 hilog，不返回错误、不阻断入库与提炼主链路。
 * 3. 实体里只放摘要/分类/时间，不塞消息原文。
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
