import { hilog } from '@kit.PerformanceAnalysisKit';
import { NotificationItem } from '../models/NotificationItem';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { ApiClientService, MessageAnalysis } from '../services/ApiClientService';
import { SettingsService } from '../utils/SettingsService';
import {
  containsAnyKeyword, classifyByRules, extractTodoDetails, extractDueTime, extractPerson, extractLocation,
  detectActionableTask
} from './RuleClassifier';
import { OnDeviceNlpService, NlpAnalysis } from '../services/OnDeviceNlpService';
import { refineTitle, refineSummary, isLikelyCopy } from './SmartRefiner';
import { extractEntities, entitiesToJson, entityTypeLabel, EntityItem } from './EntityExtractor';

const DOMAIN = 0x0003;
const TAG = 'AIExtractService';

/** 处理来源常量：与 DatabaseHelper 的 process_source 列、Dao 的 normalizeProcessSource 保持一致 */
export const PROCESS_SOURCE_API = 'api';
export const PROCESS_SOURCE_RULE = 'rule';

export class AIExtractService {
  private intelligenceDao: IntelligenceDao = new IntelligenceDao();
  private apiClient: ApiClientService = new ApiClientService();
  private settings: SettingsService = SettingsService.getInstance();
  // TASK-COMP-TECH-ENHANCE-001：端侧 NLP 增强层（旁路，不替换主链路）
  private onDeviceNlp: OnDeviceNlpService = OnDeviceNlpService.getInstance();

  async init(): Promise<void> {
    try {
      const config = await this.settings.getApiConfig();
      if (config.enabled) {
        hilog.info(DOMAIN, TAG, 'AI service initialized with API mode: %{public}s', config.model);
      } else {
        hilog.info(DOMAIN, TAG, 'AI service initialized with rule-based mode');
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'AI service init failed: %{public}s', String(error));
    }
  }

  /**
   * 提炼并入库。
   * @returns 本次新插入的 intelligence_item.id 列表（2.3.0 收口：供 NotificationListenerService
   *          对新 TODO 自动挂代理提醒；黑名单过滤/失败条目不包含在内）。
   */
  async processNotifications(notifications: NotificationItem[]): Promise<number[]> {
    if (notifications.length === 0) {
      return [];
    }

    const config = await this.settings.getApiConfig();

    if (config.enabled && config.apiKey) {
      return await this.apiProcess(notifications);
    } else {
      return await this.mockProcess(notifications);
    }
  }

  /**
   * 用API处理消息。
   * TASK-03-R1：只有携带有效分析结果的消息才入库并标记 process_source='api'；
   * API 空结果/异常/单条无效的消息转交 mockProcess 走规则回退（标 'rule'），
   * 绝不把无效结果以 0.6 置信度直接入库，也不会对同一消息重复入库。
   *
   * 异常边界：API 请求阶段（analyzeMessages 调用）失败才全量回退到规则引擎；
   * 进入逐条持久化阶段后，任何单条异常只将该条放入 unmatched 走规则回退，
   * 不会触发全量 mockProcess，已成功写入的 API 结果不会重复。
   *
   * 项 7 修复：API 标题/摘要被判定「照搬原文」后不再整条丢弃，
   * 而是回退 SmartRefiner 的离线提炼结果；保证任何落库条目 summary 非空、非原文照搬。
   */
  private async apiProcess(notifications: NotificationItem[]): Promise<number[]> {
    const insertedIds: number[] = [];
    // 黑名单预过滤（与 mockProcess 同一规则、同一优先级：黑名单高于白名单）。
    // 命中黑名单的通知不发送给外部 AI API，也不进入情报入库或规则回退流程。
    let blacklist: string[] = [];
    try {
      blacklist = await this.settings.getBlacklistKeywords();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to load blacklist for API pre-filter: %{public}s', String(e));
    }

    const candidates: NotificationItem[] = [];
    let blacklistedCount: number = 0;
    for (const notification of notifications) {
      if (containsAnyKeyword(notification.content, blacklist)) {
        blacklistedCount++;
        hilog.info(DOMAIN, TAG, 'Message filtered by blacklist before API request');
        continue;
      }
      candidates.push(notification);
    }

    if (candidates.length === 0) {
      hilog.info(DOMAIN, TAG, 'All %d notifications filtered by blacklist, skip API request', blacklistedCount);
      return insertedIds;
    }

    const messages: string[] = candidates.map((n: NotificationItem): string => {
      const sender = n.sender ? n.sender + ': ' : '';
      return '[' + n.appName + '] ' + sender + n.content;
    });

    // === 阶段一：API 请求阶段 ===
    // 此阶段尚未有任何条目入库，失败时全量回退到规则引擎是安全的
    // 回退对象仅为通过黑名单预过滤的 candidates，黑名单项不参与规则回退。
    let results: MessageAnalysis[];
    try {
      results = await this.apiClient.analyzeMessages(messages);
    } catch (apiError) {
      hilog.error(DOMAIN, TAG, 'API request failed, fallback to rule-based: %{public}s', String(apiError));
      return await this.mockProcess(candidates);
    }

    if (results.length === 0) {
      hilog.warn(DOMAIN, TAG, 'API returned empty, fallback to rule-based');
      return await this.mockProcess(candidates);
    }

    // === 阶段二：逐条持久化阶段 ===
    // 此阶段已有条目陆续入库，任何单条异常只影响该条，不触发全量回退
    const unmatched: NotificationItem[] = [];
    for (let i = 0; i < candidates.length; i++) {
      const notification = candidates[i];
      try {
        const result = results.find((r: MessageAnalysis): boolean => r.index === i + 1);

        if (!result || !this.isValidAnalysis(result)) {
          hilog.warn(DOMAIN, TAG, 'API result missing/invalid for index %d, fallback to rule', i + 1);
          unmatched.push(notification);
          continue;
        }

        // 端侧 NLP 实体补充（能力不可用时静默降级，规则提取结果不受影响）
        const nlp: NlpAnalysis = await this.onDeviceNlp.analyze(notification.content);
        const mergedEntities: EntityItem[] = this.buildEntities(notification.content, nlp);

        const category: IntelligenceCategory = this.mapCategory(result.category);
        const dueTime: string = this.trimOrEmpty(result.dueTime);
        const location: string = this.trimOrEmpty(result.location);
        const aiPerson: string = this.trimOrEmpty(result.person);
        const person: string = aiPerson.length > 0 ? aiPerson : (notification.sender ?? '');

        const intelligence = new IntelligenceItem();
        intelligence.notificationId = notification.id;
        intelligence.category = category;

        // 标题：API 提炼经防搬运校验；照搬/为空回退 SmartRefiner，不再整条丢弃
        let title: string = this.sanitizeTitle(result.actionItem, notification.content);
        if (title.length === 0) {
          title = refineTitle(notification.content, category, dueTime, location);
        }
        intelligence.actionItem = title;
        // 架构 2.3.5：API 结果同样按「分类性质 + 实际可执行性」分离落库
        intelligence.hasAction = category !== IntelligenceCategory.IGNORE &&
          (category === IntelligenceCategory.TODO || detectActionableTask(notification.content, dueTime) ||
            (dueTime.length > 0 && result.actionItem.trim().length > 0));

        // 摘要：API 摘要照搬/为空回退 SmartRefiner；保证落库 summary 非空、非原文照搬
        let summary: string = this.sanitizeSummary(result.summary, notification.content);
        if (summary.length === 0) {
          summary = refineSummary(notification.content, category, dueTime, location, person, mergedEntities);
        }
        intelligence.summary = summary;

        intelligence.dueTime = dueTime;
        intelligence.location = location;
        intelligence.person = person;
        intelligence.confidence = result.confidence;
        intelligence.processSource = PROCESS_SOURCE_API;
        intelligence.timestamp = Date.now();
        intelligence.isRead = false;
        intelligence.isCompleted = false;
        intelligence.appName = notification.appName;
        intelligence.sender = notification.sender;
        intelligence.groupName = notification.groupName;
        intelligence.entities = entitiesToJson(mergedEntities);

        const newId: number = await this.intelligenceDao.insert(intelligence);
        if (newId > 0) {
          insertedIds.push(newId);
        }
      } catch (processError) {
        hilog.error(DOMAIN, TAG, 'API entry processing failed for index %d, fallback to rule: %{public}s',
          i + 1, String(processError));
        unmatched.push(notification);
      }
    }

    // 未命中有效结果的消息走规则回退；mockProcess 只处理这些消息，不重复入库
    if (unmatched.length > 0) {
      const fallbackIds: number[] = await this.mockProcess(unmatched);
      for (const id of fallbackIds) {
        insertedIds.push(id);
      }
    }

    hilog.info(DOMAIN, TAG, 'API processed %d notifications (%d blacklisted, %d matched, %d rule fallback)',
      notifications.length, blacklistedCount, candidates.length - unmatched.length, unmatched.length);
    return insertedIds;
  }

  /** 安全取串：接口声明为 string，运行时仍可能拿到 undefined */
  private trimOrEmpty(value: string | undefined): string {
    if (value === undefined || value === null) {
      return '';
    }
    return String(value).trim();
  }

  /** 截断并加省略号（按字符数，中文按字计） */
  private clampText(text: string, max: number): string {
    if (text.length <= max) {
      return text;
    }
    return text.substring(0, max) + '…';
  }

  /** 取端侧 NLP 指定类别实体文本；实体类型做大小写无关归一化。 */
  private firstNlpEntity(nlp: NlpAnalysis, kind: 'name' | 'location'): string {
    if (!nlp.available) {
      return '';
    }
    const targets: string[] = kind === 'name' ? ['name', 'person'] : ['location', 'place'];
    for (const entity of nlp.entities) {
      const typeText: string = entity.type.toLowerCase();
      if (targets.indexOf(typeText) >= 0) {
        return entity.text;
      }
    }
    return '';
  }

  /**
   * 合并规则实体与端侧 NLP 实体（R3 §5.4）。
   * 规则提取先行；NLP 结果按类型映射补全，type+text 去重；NLP 不可用则只返回规则结果。
   * NLP 类型映射：datetime→datetime, name→person, location→location,
   * phoneNo→phone, email→email, url→url。
   */
  private buildEntities(content: string, nlp: NlpAnalysis): EntityItem[] {
    const merged: EntityItem[] = extractEntities(content);
    if (!nlp.available) {
      return merged;
    }
    const NLP_TYPE_MAP: Record<string, string> = {
      'datetime': 'datetime',
      'name': 'person',
      'location': 'location',
      'phoneno': 'phone',
      'email': 'email',
      'url': 'url'
    };
    for (const entity of nlp.entities) {
      const typeText: string = entity.type.toLowerCase();
      const mapped: string | undefined = NLP_TYPE_MAP[typeText];
      if (mapped === undefined || mapped.length === 0) {
        continue;
      }
      const text: string = entity.text.trim();
      if (text.length === 0) {
        continue;
      }
      let exists: boolean = false;
      for (const e of merged) {
        if (e.type === mapped && e.text === text) {
          exists = true;
          break;
        }
      }
      if (!exists) {
        merged.push({ type: mapped, label: entityTypeLabel(mapped), text: text });
      }
    }
    return merged;
  }

  /**
   * 标题清洗 + 防搬运。返回空串 = API 侧没有可用的提炼标题，
   * 调用方回退 SmartRefiner 提炼结果（项 7 修复，不再整条丢弃）。
   *
   * 处理项：去引号包裹 → 去「无明确待办」占位 → 搬运检测 → 超长压缩到 15 字。
   */
  private sanitizeTitle(rawTitle: string, rawContent: string): string {
    let t: string = this.trimOrEmpty(rawTitle);
    t = t.replace(/^["'“”「」『』【】]+/, '').replace(/["'“”「」『』【】]+$/, '').trim();
    if (t.length === 0) {
      return '';
    }
    // 模型对闲聊/无语义输入的约定占位值，不是标题
    if (t.indexOf('无明确待办') >= 0) {
      return '';
    }
    if (isLikelyCopy(t, rawContent)) {
      hilog.warn(DOMAIN, TAG, 'Title rejected as raw copy: %{public}s', t);
      return '';
    }
    if (t.length > 20) {
      t = this.clampText(t, 15);
    }
    return t;
  }

  /**
   * 摘要清洗：照搬原文的摘要返回空串（调用方回退 SmartRefiner 合成摘要），
   * 不做「截前 50 字」这种自欺欺人的降级——那仍然是原文。
   */
  private sanitizeSummary(rawSummary: string, rawContent: string): string {
    const s: string = this.trimOrEmpty(rawSummary);
    if (s.length === 0) {
      return '';
    }
    if (isLikelyCopy(s, rawContent)) {
      hilog.warn(DOMAIN, TAG, 'Summary rejected as raw copy (len=%{public}d)', s.length);
      return '';
    }
    return this.clampText(s, 50);
  }

  /** API 结果有效性校验：类别必须是已知枚举值，置信度在 [0,1] 区间 */
  private isValidAnalysis(result: MessageAnalysis): boolean {
    const knownCategories: string[] = ['MENTION_ME', 'TODO', 'IMPORTANT', 'IGNORE', 'OTHER'];
    if (knownCategories.indexOf(result.category) < 0) {
      return false;
    }
    if (typeof result.confidence !== 'number' || result.confidence < 0 || result.confidence > 1) {
      return false;
    }
    return true;
  }

  /**
   * 规则引擎兜底（没配API时用）
   * 优先级：黑名单不入库 > 白名单标重要 > 关键词分类 > 其他
   * 每条消息的过滤、分类、对象构建及数据库插入均独立异常隔离，单条失败不中断同批次其他消息。
   *
   * 项 7 修复：标题/摘要改由 SmartRefiner 离线提炼——
   * 单句消息不再返回空摘要；TODO 不再因 actionItem 为空丢弃整条记录；
   * 落库 summary 始终非空、非原文照搬。
   */
  private async mockProcess(notifications: NotificationItem[]): Promise<number[]> {
    const insertedIds: number[] = [];
    let whitelist: string[] = [];
    let blacklist: string[] = [];
    try {
      whitelist = await this.settings.getWhitelistKeywords();
      blacklist = await this.settings.getBlacklistKeywords();
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to load whitelist/blacklist: %{public}s', String(e));
    }

    let successCount = 0;
    let failCount = 0;
    for (const notification of notifications) {
      try {
        // 黑名单命中：不入库，优先级最高
        if (containsAnyKeyword(notification.content, blacklist)) {
          hilog.info(DOMAIN, TAG, 'Message filtered by blacklist');
          continue;
        }

        // 白名单命中：优先标为重要；未命中走正常分类
        const isWhitelisted = containsAnyKeyword(notification.content, whitelist);
        const category = isWhitelisted
          ? IntelligenceCategory.IMPORTANT
          : classifyByRules(notification.content);

        // 端侧 NLP：本地实体识别，仅作校验日志与截止时间兜底输入；能力不可用时静默降级
        const nlp: NlpAnalysis = await this.onDeviceNlp.analyze(notification.content);
        if (nlp.available) {
          hilog.info(DOMAIN, TAG, 'On-device NLP checked, entities=%{public}d', nlp.entities.length);
        }
        // 规则实体 + NLP 实体合并去重，写入 intelligence.entities
        const mergedEntities: EntityItem[] = this.buildEntities(notification.content, nlp);

        // R24/R25：人物先取端侧 NLP 人名实体，再走规则称谓提取，最后回退发送者；
        // 地点先取 NLP 地点实体，再走规则场所词提取，抽不到留空，不臆造。
        let person: string = this.firstNlpEntity(nlp, 'name');
        if (person.length === 0) {
          person = extractPerson(notification.content);
        }
        if (person.length === 0) {
          person = notification.sender ?? '';
        }
        let location: string = this.firstNlpEntity(nlp, 'location');
        if (location.length === 0) {
          location = extractLocation(notification.content);
        }

        const intelligence = new IntelligenceItem();
        intelligence.notificationId = notification.id;
        intelligence.category = category;

        let dueTime: string = '';
        let hasAction: boolean = false;
        // 架构 R2-B：分类标签只表达消息性质；所有非 IGNORE 消息都尝试抽时间与行动项，
        // 真正决定「进待办 / 挂提醒 / 被助理当待办检索」的是 hasAction，不再要求 category === TODO。
        if (category !== IntelligenceCategory.IGNORE) {
          const todoDetails = extractTodoDetails(notification.content, notification.timestamp);
          dueTime = todoDetails.dueTime;
          // 增强层：规则解析不出截止时间时，用端侧识别的 DATETIME 实体再跑一次规则解析。
          // 主链路结果非空时完全不介入，故不影响既有语义测试口径。
          if (dueTime.length === 0 && nlp.available) {
            for (const entity of nlp.entities) {
              // EntityType.DATETIME 的字符串值为 'datetime'
              if (entity.type === 'datetime') {
                const retry = extractDueTime(entity.text, notification.timestamp);
                if (retry.length > 0) {
                  dueTime = retry;
                  hilog.info(DOMAIN, TAG, 'On-device NLP supplied dueTime from entity: %{public}s',
                    entity.text);
                  break;
                }
              }
            }
          }
          hasAction = category === IntelligenceCategory.TODO || detectActionableTask(notification.content, dueTime);
          // 标题由 SmartRefiner 提炼：非空、非照搬；只有确实可执行才写行动项，纯情报留空
          intelligence.actionItem = hasAction
            ? refineTitle(notification.content, category, dueTime, location)
            : '';
        }
        intelligence.hasAction = hasAction;

        // 摘要由 SmartRefiner 合成：结构化事实优先，兜底通用句；单句消息不再置空
        intelligence.summary = refineSummary(notification.content, category, dueTime, location, person, mergedEntities);
        intelligence.dueTime = dueTime;
        intelligence.person = person;
        intelligence.location = location;

        intelligence.confidence = 0.6;
        // 规则引擎产物（含直接规则、白名单提权、API 降级回退）统一标记来源
        intelligence.processSource = PROCESS_SOURCE_RULE;
        intelligence.timestamp = Date.now();
        intelligence.isRead = false;
        intelligence.isCompleted = false;
        intelligence.appName = notification.appName;
        intelligence.sender = notification.sender;
        intelligence.groupName = notification.groupName;
        intelligence.entities = entitiesToJson(mergedEntities);

        const newId: number = await this.intelligenceDao.insert(intelligence);
        if (newId > 0) {
          insertedIds.push(newId);
        }
        successCount++;
      } catch (processError) {
        failCount++;
        hilog.error(DOMAIN, TAG, 'Rule-based processing failed for one entry: %{public}s', String(processError));
      }
    }

    hilog.info(DOMAIN, TAG, 'Rule-based processed %d notifications (%d succeeded, %d failed)',
      notifications.length, successCount, failCount);
    return insertedIds;
  }

  private mapCategory(apiCategory: string): IntelligenceCategory {
    if (apiCategory === 'MENTION_ME') {
      return IntelligenceCategory.MENTION_ME;
    }
    if (apiCategory === 'TODO') {
      return IntelligenceCategory.TODO;
    }
    if (apiCategory === 'IMPORTANT') {
      return IntelligenceCategory.IMPORTANT;
    }
    return IntelligenceCategory.OTHER;
  }

  async generateDailyBrief(): Promise<string> {
    let todayItems: IntelligenceItem[];
    try {
      todayItems = await this.intelligenceDao.getTodaySummary();
    } catch (error) {
      // ENG-005-R2：查询失败返回错误简报，而不是把异常抛给（可能的）调用方导致崩溃
      hilog.error(DOMAIN, TAG, 'Generate daily brief failed: %{public}s', String(error));
      return '今日情报简报生成失败，请稍后重试。';
    }

    if (todayItems.length === 0) {
      return '今日暂无重要情报。';
    }

    const mentionCount = todayItems.filter((i: IntelligenceItem): boolean => i.category === IntelligenceCategory.MENTION_ME).length;
    const todoCount = todayItems.filter((i: IntelligenceItem): boolean => i.hasAction).length;
    const importantCount = todayItems.filter((i: IntelligenceItem): boolean => i.category === IntelligenceCategory.IMPORTANT).length;

    return '今日情报简报：\n- @你的消息 ' + mentionCount + ' 条\n- 待办事项 ' + todoCount + ' 个\n- 重要通知 ' + importantCount + ' 条';
  }
}
