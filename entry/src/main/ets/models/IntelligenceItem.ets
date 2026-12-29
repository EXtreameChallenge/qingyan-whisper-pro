/**
 * 情报分类枚举
 */
export enum IntelligenceCategory {
  MENTION_ME = 'MENTION_ME',
  TODO = 'TODO',
  IMPORTANT = 'IMPORTANT',
  OTHER = 'OTHER',
  IGNORE = 'IGNORE'
}

/**
 * 情报数据模型
 */
@ObservedV2
export class IntelligenceItem {
  @Trace id: number = 0;
  @Trace notificationId: number = 0;
  @Trace category: IntelligenceCategory = IntelligenceCategory.IGNORE;
  @Trace summary: string = '';
  @Trace actionItem: string = '';
  /**
   * 架构 2.3.5：是否包含需要用户动手处理的可执行任务（独立于分类标签 category）。
   * 旧口径把「有没有待办」绑死在 category === TODO 上，导致 @我 / 重要通知里的
   * 真实任务既不进待办列表也不挂提醒；新口径由 AIExtractService 对所有非 IGNORE
   * 消息运行 detectActionableTask 后写入，待办查询 / 提醒 / AI 助理统一看本字段。
   */
  @Trace hasAction: boolean = false;
  @Trace dueTime: string = '';
  /**
   * R24：地点（如「第一会议室」「B 座二楼」）。
   * 与 dueTime 同源——都由大模型从原文抽取；抽不到就留空，不臆造。
   */
  @Trace location: string = '';
  /**
   * R25：相关人物（如「王工」「张经理」）。
   * 与 time/location 同源——由大模型从原文抽取；抽不到就留空，不臆造。
   * UI 侧约定：空串代表「没有这条信息」，详情页直接隐藏该行，不显示「人物：无」。
   */
  @Trace person: string = '';
  @Trace confidence: number = 0;
  /**
   * 处理来源标识：'api' = API 提炼成功；'rule' = 规则引擎产物（含降级/白名单路径）；
   * 'legacy' = v4 迁移前的历史数据（来源未知）。空值或未知值在读取时降级为 legacy。
   */
  @Trace processSource: string = 'legacy';
  @Trace timestamp: number = 0;
  @Trace isRead: boolean = false;
  @Trace isCompleted: boolean = false;
  @Trace appName: string = '';
  @Trace sender: string = '';
  @Trace groupName: string = '';
  /**
   * 实体 JSON 字符串（R3 §5.3）：EntityItem 数组序列化结果，
   * 类型含 datetime/location/person/org/course/money/phone/email/url/file/activity/item。
   * 空实体缺省 '{}'；解析由 EntityExtractor.parseEntities 完成。
   */
  @Trace entities: string = '{}';
  @Trace priority: number = 0; // 0=普通, 1=重要
}
