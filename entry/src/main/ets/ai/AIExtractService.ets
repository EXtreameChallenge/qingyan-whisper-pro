import { hilog } from '@kit.PerformanceAnalysisKit';
import { NotificationItem } from '../models/NotificationItem';
import { IntelligenceItem, IntelligenceCategory } from '../models/IntelligenceItem';
import { IntelligenceDao } from '../database/IntelligenceDao';
import { ApiClientService, MessageAnalysis } from '../services/ApiClientService';
import { SettingsService } from '../utils/SettingsService';
import { containsAnyKeyword, classifyByRules, extractTodoDetails, extractDueTime, extractPerson, extractLocation, cleanActionText } from './RuleClassifier';
import { OnDeviceNlpService, NlpAnalysis } from '../services/OnDeviceNlpService';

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

  async processNotifications(notifications: NotificationItem[]): Promise<void> {
    if (notifications.length === 0) {
      return;
    }

    const config = await this.settings.getApiConfig();

    if (config.enabled && config.apiKey) {
      await this.apiProcess(notifications);
    } else {
      await this.mockProcess(notifications);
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
   */
  private async apiProcess(notifications: NotificationItem[]): Promise<void> {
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
      return;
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
      await this.mockProcess(candidates);
      return;
    }

    if (results.length === 0) {
      hilog.warn(DOMAIN, TAG, 'API returned empty, fallback to rule-based');
      await this.mockProcess(candidates);
      return;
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

        const intelligence = new IntelligenceItem();
        intelligence.notificationId = notification.id;
        intelligence.category = this.mapCategory(result.category);
        intelligence.summary = this.sanitizeSummary(result.summary, notification.content);
        // R25：标题（契约字段 title）必须经过「防搬运」校验。
        // 分类为 TODO 却拿不出一个真正提炼过的标题时，不写库、转交规则回退——
        // 这是本轮"AI 原封不动搬运原文"的核心修复点：宁可降级，也不落一条原文标题。
        const title: string = this.sanitizeTitle(result.actionItem, notification.content);
        if (result.category === 'TODO' && title.length === 0) {
          hilog.warn(DOMAIN, TAG, 'API title empty or copied for index %d, fallback to rule', i + 1);
          unmatched.push(notification);
          continue;
        }
        intelligence.actionItem = title;
        intelligence.dueTime = this.trimOrEmpty(result.dueTime);
        // R24：地点是新增的可选字段——老 prompt/其他模型可能不返回，
        // 声明为 string 的接口在运行时仍可能拿到 undefined，故显式兜底成空串。
        intelligence.location = this.trimOrEmpty(result.location);
        // R25：人物。模型没给就用消息发送者（事实来源，不是臆造）。
        const aiPerson: string = this.trimOrEmpty(result.person);
        intelligence.person = aiPerson.length > 0 ? aiPerson : (notification.sender ?? '');
        intelligence.confidence = result.confidence;
        intelligence.processSource = PROCESS_SOURCE_API;
        intelligence.timestamp = Date.now();
        intelligence.isRead = false;
        intelligence.isCompleted = false;
        intelligence.appName = notification.appName;
        intelligence.sender = notification.sender;
        intelligence.groupName = notification.groupName;

        await this.intelligenceDao.insert(intelligence);
      } catch (processError) {
        hilog.error(DOMAIN, TAG, 'API entry processing failed for index %d, fallback to rule: %{public}s',
          i + 1, String(processError));
        unmatched.push(notification);
      }
    }

    // 未命中有效结果的消息走规则回退；mockProcess 只处理这些消息，不重复入库
    if (unmatched.length > 0) {
      await this.mockProcess(unmatched);
    }

    hilog.info(DOMAIN, TAG, 'API processed %d notifications (%d blacklisted, %d matched, %d rule fallback)',
      notifications.length, blacklistedCount, candidates.length - unmatched.length, unmatched.length);
  }

  /** 安全取串：接口声明为 string，运行时仍可能拿到 undefined */
  private trimOrEmpty(value: string | undefined): string {
    if (value === undefined || value === null) {
      return '';
    }
    return String(value).trim();
  }

  /**
   * 归一化用于「是否照搬」判定：去空白、去标点、去大小写差异。
   * 中文场景下"是否同一句话"用去标点后的子串关系判断就足够，不需要分词或编辑距离。
   */
  private normalizeForCompare(text: string): string {
    return text
      .replace(/\s+/g, '')
      .replace(/[，。！？、；：""''（）()【】\[\]…—\-~·,.!?;:'"]/g, '')
      .toLowerCase();
  }

  /**
   * 是否疑似把原文搬了过来。
   *
   * 判据（任一成立即算搬运）：
   *   A. 归一化后 title 与原文完全相同；
   *   B. title 是原文的连续子串，长度 >= 12 且覆盖原文 >= 60%；
   *   C. **原文整体出现在 title 里**，且 title 只比原文多出 <= 8 个字符
   *      —— 实测高频形态：prompt 里每条消息带 `[应用名] 发送者: ` 前缀，
   *      模型把这个前缀连同正文一起抄进 title，B 判据就会漏判（本轮实测踩到）。
   *
   * 为什么不用编辑距离：真实事故是整句复制，子串 + 覆盖率/前缀余量足够命中；
   * 而「准备数据报表」这类真提炼只是一小段碎片，不会被误杀。
   */
  private isLikelyCopy(title: string, raw: string): boolean {
    const t: string = this.normalizeForCompare(title);
    const r: string = this.normalizeForCompare(raw);
    if (t.length === 0 || r.length === 0) {
      return false;
    }
    if (t === r) {
      return true;
    }
    // B：title 被原文包含
    if (t.length >= 12 && r.indexOf(t) >= 0 && t.length * 100 / r.length >= 60) {
      return true;
    }
    // C：原文被 title 包含（模型把整条消息 + 前缀一起抄了）
    if (r.length >= 8 && t.indexOf(r) >= 0 && t.length - r.length <= 8) {
      return true;
    }
    return false;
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
   * 标题清洗 + 防搬运。返回空串 = 这条没有可用的提炼标题，调用方应降级。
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
    if (this.isLikelyCopy(t, rawContent)) {
      hilog.warn(DOMAIN, TAG, 'Title rejected as raw copy: %{public}s', t);
      return '';
    }
    if (t.length > 20) {
      t = this.clampText(t, 15);
    }
    return t;
  }

  /**
   * 摘要清洗：照搬原文的摘要直接丢弃（空串在 UI 侧代表"没有此信息"、整行隐藏），
   * 不做"截前 50 字"这种自欺欺人的降级——那仍然是原文。
   */
  private sanitizeSummary(rawSummary: string, rawContent: string): string {
    const s: string = this.trimOrEmpty(rawSummary);
    if (s.length === 0) {
      return '';
    }
    if (this.isLikelyCopy(s, rawContent)) {
      hilog.warn(DOMAIN, TAG, 'Summary rejected as raw copy (len=%{public}d)', s.length);
      return '';
    }
    return this.clampText(s, 50);
  }

  /**
   * 规则路径的摘要：取第一句（句号/问号/感叹号/换行切分），压到 40 字。
   * 旧实现是 `content.substring(0, 80)`——把 80 字原文当作摘要，正是"没提炼"的观感来源。
   *
   * R25 红线：消息只有一句时，"第一句"就是整条原文——此时返回空串（UI 整行隐藏），
   * 也不把原文全文当摘要落库。多句消息取第一句属合理摘录，不受此限。
   */
  private buildRuleSummary(content: string): string {
    const text: string = content === undefined || content === null ? '' : content.trim();
    if (text.length === 0) {
      return '';
    }
    const parts: string[] = text.split(/[。！？\n]/).filter((s: string): boolean => s.trim().length > 0);
    if (parts.length <= 1) {
      // 单句消息：第一句 == 全文，按红线不落原文
      return '';
    }
    return this.clampText(parts[0].trim(), 40);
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
   */
  private async mockProcess(notifications: NotificationItem[]): Promise<void> {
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

        const intelligence = new IntelligenceItem();
        intelligence.notificationId = notification.id;
        intelligence.category = category;
        // R25：规则路径同样不做「整段原文入 summary」——取第一句并压到 40 字，
        // 并在 UI 侧以 processSource='rule' 标明这是规则产物而非 AI 提炼。
        intelligence.summary = this.buildRuleSummary(notification.content);

        // TASK-05-IMPLEMENT-001：TODO 类别提取行动项和截止时间
        if (category === IntelligenceCategory.TODO) {
          const todoDetails = extractTodoDetails(notification.content, notification.timestamp);
          // R25：规则抽出来的"动作"如果仍是整段原文（原文很短时可能出现），
          // 压缩到 18 字以内，避免列表里出现一条与原文等长的"标题"。
          intelligence.actionItem = this.clampText(cleanActionText(todoDetails.actionItem), 18);
          // 增强层：规则解析不出截止时间时，用端侧识别的 DATETIME 实体再跑一次规则解析。
          // 主链路结果非空时完全不介入，故不影响已通过的 41/41 与 130 条回归。
          let dueTime = todoDetails.dueTime;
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
          intelligence.dueTime = dueTime;
          // W5-FIX②b：归类为待办却抽不出有效行动项时，不落一条空待办记录。
          // 避免「导入后待办列表出现无标题空卡片」的驳回问题。
          if (intelligence.actionItem.length === 0) {
            hilog.info(DOMAIN, TAG, 'TODO dropped: empty actionItem after extraction');
            continue;
          }
        } else {
          intelligence.actionItem = '';
          intelligence.dueTime = '';
        }

        intelligence.confidence = 0.6;
        // 规则引擎产物（含直接规则、白名单提权、API 降级回退）统一标记来源
        intelligence.processSource = PROCESS_SOURCE_RULE;
        // REWORK-D：人物先取端侧 NLP 人名实体，再走规则称谓提取，最后回退发送者；
        // 地点先取 NLP 地点实体，再走规则场所词提取，抽不到留空，不臆造。
        let person: string = this.firstNlpEntity(nlp, 'name');
        if (person.length === 0) {
          person = extractPerson(notification.content);
        }
        if (person.length === 0) {
          person = notification.sender ?? '';
        }
        intelligence.person = person;
        let location: string = this.firstNlpEntity(nlp, 'location');
        if (location.length === 0) {
          location = extractLocation(notification.content);
        }
        intelligence.location = location;
        intelligence.timestamp = Date.now();
        intelligence.isRead = false;
        intelligence.isCompleted = false;
        intelligence.appName = notification.appName;
        intelligence.sender = notification.sender;
        intelligence.groupName = notification.groupName;

        await this.intelligenceDao.insert(intelligence);
        successCount++;
      } catch (processError) {
        failCount++;
        hilog.error(DOMAIN, TAG, 'Rule-based processing failed for one entry: %{public}s', String(processError));
      }
    }

    hilog.info(DOMAIN, TAG, 'Rule-based processed %d notifications (%d succeeded, %d failed)',
      notifications.length, successCount, failCount);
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
    const todoCount = todayItems.filter((i: IntelligenceItem): boolean => i.category === IntelligenceCategory.TODO).length;
    const importantCount = todayItems.filter((i: IntelligenceItem): boolean => i.category === IntelligenceCategory.IMPORTANT).length;

    return '今日情报简报：\n- @你的消息 ' + mentionCount + ' 条\n- 待办事项 ' + todoCount + ' 个\n- 重要通知 ' + importantCount + ' 条';
  }
}
