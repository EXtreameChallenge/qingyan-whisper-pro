import { IntelligenceCategory } from '../models/IntelligenceItem';

/**
 * TASK-03-R1：规则引擎分类器（生产逻辑的唯一实现）。
 * AIExtractService 与 ohosTest 测试共同导入本文件，
 * 测试不再复制关键词规则（修复 RuleEngineTest 的假规则副本问题）。
 *
 * 分类优先级（D-009 ⑤，固定，首层命中即返回）：
 *   L1 强重要 → L2 @我 → L3 A类 → L4 B类 → L5 C类 → L6 其他
 *
 * D-009 分层语义规则（依据 D-009 原文 + FINALIZATION-001 + ERRATA-001 补正方案）：
 * - 「请、要、需要、截止」仅为辅助语义信号，不进入动作触发词表，单独出现不触发 TODO；
 * - TODO 必须有真实行动意图：动作短语 + 近距语境（指令/时限/时序），并通过 G1~G6 守卫；
 * - 礼貌套语、个人意愿、情绪叙述、名词性表达、否定取消、已完成态不判为 TODO；
 * - 单独截止日期说明不构成待办，日期解析与分类分离（extractDueTime 保持不变）。
 *
 * TASK-05-IMPLEMENT-001：新增 extractTodoDetails。
 * TASK-05-IMPLEMENT-FIX-002：修复中文数字、星期前缀误判、时间边界、截止表达统一。
 */

// ==================== D-009 分层语义规则词表 ====================

/** L1 强重要关键词（D-009 ⑦：边界不扩展） */
const STRONG_IMPORTANT_KEYWORDS: string[] = ['@所有人', '@全体', '紧急', '重要通知'];

/** L2 @我 关键词 */
const MENTION_KEYWORDS: string[] = ['@我', '@你', '请回复', '请回答', '麻烦回复', '请确认'];

/**
 * A 类：确定性任务短语（白名单，命中即 TODO，受全部守卫过滤）。
 * 词表以 ERRATA-001 第二节唯一最终词表为准，不自行扩充。
 */
const A_CLASS_PHRASES: string[] = [
  '交作业', '交报告', '交材料', '交文档', '交表', '交方案', '交总结',
  '交论文', '交税', '交费', '交钱', '交款', '交卷', '发群里'
];

/** B 类：祈使「交」前缀指令标记 */
const B_PREFIXES: string[] = ['请', '要', '需', '去', '赶紧'];

/** B 类「交」后真实动作续字白名单（交位于句末亦算触发） */
const JIAO_CONTINUATION: string[] = ['接', '付'];

/** C_SUBMIT：提交类（语境敏感） */
const C_SUBMIT: string[] = ['提交', '上交'];

/** C_CTX：多义动作（语境敏感） */
const C_CTX: string[] = ['完成', '处理', '整理', '安排', '准备', '参加'];

/** D-009 ① 唯一授权辅助信号：只派生为语境信号，绝不进入动作触发词表 */
const AUXILIARY_SIGNALS: string[] = ['请', '要', '需要', '截止'];

/** 辅助信号中的指令类（过滤掉时限类「截止」） */
const AUX_VERBAL: string[] = AUXILIARY_SIGNALS.filter((x: string): boolean => x !== '截止');

/** 非 D-009① 的指令/承诺标记 */
const OTHER_INSTRUCTION: string[] = ['务必', '麻烦', '赶紧', '记得', '负责'];

/** 指令/承诺语境标记（由 AUX_VERBAL 派生拼接，数组被真正读取） */
const INSTRUCTION_MARKERS: string[] = AUX_VERBAL.concat(OTHER_INSTRUCTION);

/** 时限标记正则（「截止」取自 AUXILIARY_SIGNALS，并入时限语境） */
const TIME_WORDS_PAT: RegExp = /(今天|明天|后天|(?:本|下)?周[一二三四五六日天]|前|截至|时候|点|号|周五|下周一|本周五|截止)/;

/** 时序/链式标记 */
const SEQUENCE_MARKERS: string[] = ['后', '然后', '接着', '再', '并', '同步', '通知', '汇报', '反馈'];

/** G3 否定词 */
const NEGATIVES: string[] = ['不', '没', '没有', '别', '勿', '未', '不用', '不必'];

/** G3 保留型控制动词（否定作用于控制动词，内嵌动作保留） */
const RETAIN_VERBS: string[] = ['忘记', '忘了', '漏', '忽略', '疏忽', '忘'];

/** G3 取消型控制动词（否定作用于控制动词，内嵌动作排除） */
const CANCEL_VERBS: string[] = ['安排', '让', '叫', '要求', '希望', '打算', '计划', '准备', '考虑', '督促', '建议', '允许', '阻止', '禁止', '劝'];

/** G2 接收动词 */
const RECV_VERBS: string[] = ['查收', '收到', '领取', '下载', '获取', '拿', '取', '收', '查看'];

/** G6 名词化后缀 */
const NOMINAL_SUFFIX: string[] = ['情况', '事项', '人数', '流程', '率', '度', '数', '量', '状态', '计划', '方案', '工作', '内容', '进度', '结果', '清单'];

/** G6-NOUNLEFT：C 类名词中心语左邻复合头 */
const NOUN_LEFT: string[] = ['会议', '活动', '项目', '数据', '信息', '任务', '工作', '方案', '计划', '资料', '文件', '内容', '业务', '运营', '课程', '人员', '学员', '学生', '团队', '本次'];

/** G2 时序/介入标记（存在则视为独立后续动作，不按接收宾语排除） */
const TEMP_MARKERS: string[] = ['后', '然后', '接着', '再', '并', '，', '。', '以及', '且'];

/** 动词集合：用于判断「否定词—动作」之间是否夹入动词 */
const VERB_SET: string[] = RECV_VERBS.concat(RETAIN_VERBS, CANCEL_VERBS, C_SUBMIT, C_CTX);

/** G 类：显式待办标记（R2-2.1.2 新增，非动作词表扩充，独立分支）
 *  体验版驳回「首页-导入并提炼：无法提炼待办事项」的修法：
 *  群消息本身常直接写明「待办」「待办事项」「□」「- [ ]」等显式标记，
 *  这类消息不需要 A/B/C 动作词表推断，命中即判 TODO。
 */
const EXPLICIT_TODO_MARKERS: string[] = ['待办', '□', '- [ ]', 'TODO', 'todo'];

/** 显式标记的失效语境：已办结/取消/无待办（避免旧记录被重复判为新待办） */
const TODO_INVALID_HINTS: string[] = [
  '已完成', '完成了', '做完', '已办结', '已处理', '已取消', '取消待办', '没有待办', '暂无待办', '无待办', '不需要'
];

/** 是否存在生效的显式待办标记 */
function hasExplicitTodoMarker(content: string): boolean {
  if (!containsAnyKeyword(content, EXPLICIT_TODO_MARKERS)) {
    return false;
  }
  return !containsAnyKeyword(content, TODO_INVALID_HINTS);
}

// ==================== 可执行任务判定（与分类标签解耦） ====================

/**
 * 架构 B：分类标签 category 只表达消息性质（@我 / 重要 / 其他），
 * 「这条消息里有没有需要用户动手做的事」由独立的 has_action 表达。
 * 下游待办列表 / 自动提醒 / AI 助理统统看 has_action，不再要求 category === 'TODO'。
 */
const ACTIONABLE_VERBS: string[] = [
  '提交', '上交', '报名', '参加', '准备', '完成', '复习', '预习', '整理', '处理', '安排',
  '领取', '缴纳', '缴费', '打印', '上传', '投稿', '填写', '确认', '预约', '申请', '签到',
  '打卡', '开班会', '开会', '集合', '测试', '考试', '答辩', '汇报', '讨论', '联系', '打扫', '布置',
  '核对', '修改', '补交', '交', '填', '写', '背', '带', '领', '买', '还', '发', '取', '寄'
];

/** 「交」后接这些字是复合词（交通/交流/交换…），不是动作 */
const JIAO_NOUN_COMPOUND: string = '通流叉换往替界友易';

/** 陈述已办结/已发布，不构成新的可执行任务 */
const ANNOUNCEMENT_DONE_PAT: RegExp = /(已发布|已更新|已统计|已结束|已完成|已截止|已办结|已经)/;

/** 回忆、转述与过去发生的事，不当作待办（D-009 对「我记得明天开会」的口径） */
const PAST_OR_RECALL_PAT: RegExp = /(我记得|我印象|听说|据说|昨天|上周|上个月|去年)/;

/** 情绪吐槽不是任务指令 */
const EMOTION_RANT_PAT: RegExp = /(烦死|累死|困死|笑死|气死|无语|好晚啊|哈哈)/;

/**
 * 判断消息是否包含「需要用户动手处理」的可执行任务。
 * 与 classifyByRules 解耦：@我 / 重要通知 / 其他类别都允许命中；
 * 分类标签本身不变，保证 D-009 语义测试口径不被改写。
 *
 * @param content 消息原文
 * @param dueTime 已解析出的截止时间（非空视为带明确时间语境）
 */
export function detectActionableTask(content: string, dueTime: string = ''): boolean {
  const text: string = (content ?? '').trim();
  if (text.length === 0) {
    return false;
  }
  if (hasExplicitTodoMarker(text)) {
    return true;
  }
  if (ANNOUNCEMENT_DONE_PAT.test(text) || EMOTION_RANT_PAT.test(text) || PAST_OR_RECALL_PAT.test(text)) {
    return false;
  }
  for (const phrase of ACTIONABLE_VERBS) {
    const positions: number[] = occurrencesOf(text, phrase);
    for (const pos of positions) {
      if (phrase === '交' && pos + 1 < text.length) {
        const nextChar: string = text.charAt(pos + 1);
        if (JIAO_NOUN_COMPOUND.indexOf(nextChar) >= 0) {
          continue;
        }
      }
      // 复用 D-009 守卫：排除「的」修饰、接收宾语、否定、完成态、系词定义、名词化后缀
      if (!isCandidate(text, phrase, pos, 'C')) {
        continue;
      }
      if (dueTime.length > 0 || contextPresentNear(text, pos, phrase)) {
        return true;
      }
      // 极短裸指令：如「交实验报告」「提交报名表」
      if (pos === 0 && text.length <= 24) {
        return true;
      }
    }
  }
  return false;
}

// ==================== 通用辅助函数 ====================

export function containsAnyKeyword(content: string, keywords: string[]): boolean {
  for (const keyword of keywords) {
    if (keyword.length > 0 && content.includes(keyword)) {
      return true;
    }
  }
  return false;
}

function containsAnyIn(text: string, list: string[]): boolean {
  for (const item of list) {
    if (item.length > 0 && text.includes(item)) {
      return true;
    }
  }
  return false;
}

/** 返回 sub 在 text 中的全部起始下标 */
function occurrencesOf(text: string, sub: string): number[] {
  const result: number[] = [];
  let idx: number = text.indexOf(sub);
  while (idx !== -1) {
    result.push(idx);
    idx = text.indexOf(sub, idx + sub.length);
  }
  return result;
}

function containsVerb(text: string): boolean {
  return containsAnyIn(text, VERB_SET);
}

function containsVerbIn(text: string, list: string[]): boolean {
  return containsAnyIn(text, list);
}

// ==================== 语境判定（仅作用于 C 类） ====================

/**
 * 近距语境判定（≤15 字窗口）：窗口内出现指令标记 / 时限标记 / 时序标记即视为具备语境。
 * 语境「近距存在」即可，不依赖固定字符距离。
 */
function contextPresentNear(content: string, pos: number, phrase: string): boolean {
  const windowStart: number = Math.max(0, pos - 15);
  const windowEnd: number = Math.min(content.length, pos + phrase.length + 15);
  const win: string = content.substring(windowStart, windowEnd);
  if (containsAnyIn(win, INSTRUCTION_MARKERS)) {
    return true;
  }
  if (TIME_WORDS_PAT.test(win)) {
    return true;
  }
  if (containsAnyIn(win, SEQUENCE_MARKERS)) {
    return true;
  }
  return false;
}

// ==================== G1~G6 守卫 ====================

/** 动作短语右邻 ≤2 字是否命中词表 */
function rightNeighborIn(content: string, pos: number, len: number, wordList: string[]): boolean {
  const tail: string = content.substring(pos + len, pos + len + 2);
  for (const w of wordList) {
    if (tail.startsWith(w)) {
      return true;
    }
  }
  return false;
}

/** 动作短语左邻是否命中词表 */
function leftNeighborIn(content: string, pos: number, wordList: string[]): boolean {
  for (const w of wordList) {
    if (pos >= w.length && content.substring(pos - w.length, pos) === w) {
      return true;
    }
  }
  return false;
}

/**
 * G2 接收宾语：动作短语为接收动词宾语，距离 ≤6 字，
 * 且其间无时序标记、无介入动词 → 排除；否则视为独立后续动作。
 */
function isReceiveObject(content: string, pos: number, phrase: string): boolean {
  for (const recv of RECV_VERBS) {
    const positions: number[] = occurrencesOf(content, recv);
    for (const rpos of positions) {
      if (rpos < pos) {
        const gap: number = pos - (rpos + recv.length);
        if (gap >= 0 && gap <= 6) {
          const between: string = content.substring(rpos + recv.length, pos);
          if (!containsAnyIn(between, TEMP_MARKERS) && !containsVerb(between)) {
            return true;
          }
        }
      }
    }
  }
  return false;
}

/**
 * G3 否定作用域（基于句法角色，非纯距离）：
 * (a) 直接否定：否定词左邻 ≤2 字且其间无介入动词 → 排除；
 * (b) 控制动词嵌套：否定词左邻 ≤6 字，保留型不排，取消型排除。
 */
function negated(content: string, pos: number): boolean {
  const left: string = content.substring(0, pos);

  // (a) 直接否定
  for (const neg of NEGATIVES) {
    const i: number = left.lastIndexOf(neg);
    if (i !== -1 && (pos - (i + neg.length)) <= 2) {
      const between: string = content.substring(i + neg.length, pos);
      if (!containsVerb(between)) {
        return true;
      }
    }
  }

  // (b) 控制动词嵌套
  for (const neg of NEGATIVES) {
    const i: number = left.lastIndexOf(neg);
    if (i !== -1 && (pos - (i + neg.length)) <= 6) {
      const between: string = content.substring(i + neg.length, pos);
      if (containsVerbIn(between, RETAIN_VERBS)) {
        return false; // 保留型 → 内嵌动作保留，不排除
      }
      if (containsVerbIn(between, CANCEL_VERBS)) {
        return true; // 取消型 → 排除
      }
    }
  }

  return false;
}

/** G4 已完成态：左邻 ≤3 字含「已/已经」，或右邻 ≤1 字为「了」；局部窗口不外延。 */
function completed(content: string, pos: number, phrase: string): boolean {
  const left: string = content.substring(0, pos);
  const leftTail3: string = left.substring(Math.max(0, left.length - 3));
  if (leftTail3.includes('已')) {
    return true;
  }
  const leftTail4: string = left.substring(Math.max(0, left.length - 4));
  if (leftTail4.includes('已经')) {
    return true;
  }
  if (pos + phrase.length < content.length && content.charAt(pos + phrase.length) === '了') {
    return true;
  }
  return false;
}

/**
 * 候选动作判定（G1→G2→G3→G4→G5→G6 顺序）：
 * 任一守卫命中即视为非动作，继续判下一短语或 OTHER。
 */
function isCandidate(content: string, phrase: string, pos: number, cls: string): boolean {
  const len: number = phrase.length;

  // G1 双向「的」修饰：左邻或右邻为「的」→ 名词性修饰
  if (pos > 0 && content.charAt(pos - 1) === '的') {
    return false;
  }
  if (pos + len < content.length && content.charAt(pos + len) === '的') {
    return false;
  }

  // G2 接收宾语
  if (isReceiveObject(content, pos, phrase)) {
    return false;
  }

  // G3 否定作用域
  if (negated(content, pos)) {
    return false;
  }

  // G4 已完成态
  if (completed(content, pos, phrase)) {
    return false;
  }

  // G5 主语/定义：右邻系词/定义
  if (rightNeighborIn(content, pos, len, ['是', '指', '属于', '表示', '叫', '称为'])) {
    return false;
  }

  // G6 名词化后缀
  if (rightNeighborIn(content, pos, len, NOMINAL_SUFFIX)) {
    return false;
  }

  // G6-NOUNLEFT：C 类名词中心语左邻复合头
  if (cls === 'C' && leftNeighborIn(content, pos, NOUN_LEFT)) {
    return false;
  }

  return true;
}

// ==================== 主分类流程 ====================

export function classifyByRules(content: string): IntelligenceCategory {
  // L1 强重要
  if (containsAnyKeyword(content, STRONG_IMPORTANT_KEYWORDS)) {
    return IntelligenceCategory.IMPORTANT;
  }

  // L2 @我
  if (containsAnyKeyword(content, MENTION_KEYWORDS)) {
    return IntelligenceCategory.MENTION_ME;
  }

  // L2.5 显式待办标记（R2-2.1.2）：消息自带「待办/□/- [ ]」等标记，无需动作词表推断
  if (hasExplicitTodoMarker(content)) {
    return IntelligenceCategory.TODO;
  }

  // L3 A 类：确定性任务短语
  for (const phrase of A_CLASS_PHRASES) {
    const positions: number[] = occurrencesOf(content, phrase);
    for (const pos of positions) {
      // 子串绕过消除：A 类「交X」若位于「提交/上交」内部，交由 C 类规则判断
      if (phrase.startsWith('交') && pos > 0) {
        const prevChar: string = content.charAt(pos - 1);
        if (prevChar === '提' || prevChar === '上') {
          continue;
        }
      }
      if (isCandidate(content, phrase, pos, 'A')) {
        return IntelligenceCategory.TODO;
      }
    }
  }

  // L4 B 类：前缀指令标记 + 交（交位于句末或后接 接/付）
  for (const prefix of B_PREFIXES) {
    const positions: number[] = occurrencesOf(content, prefix + '交');
    for (const mpos of positions) {
      const jpos: number = mpos + prefix.length;
      const after: string = (jpos + 1 < content.length) ? content.charAt(jpos + 1) : '';
      if (after === '' || JIAO_CONTINUATION.includes(after)) {
        if (isCandidate(content, '交', jpos, 'B')) {
          return IntelligenceCategory.TODO;
        }
      }
    }
  }

  // L5 C 类：语境敏感动词，须具备近距语境
  const cPhrases: string[] = C_SUBMIT.concat(C_CTX);
  for (const phrase of cPhrases) {
    const positions: number[] = occurrencesOf(content, phrase);
    for (const pos of positions) {
      if (contextPresentNear(content, pos, phrase) && isCandidate(content, phrase, pos, 'C')) {
        return IntelligenceCategory.TODO;
      }
    }
  }

  // L6 其他
  return IntelligenceCategory.OTHER;
}

// ==================== TASK-05-IMPLEMENT-001/FIX-002 新增 ====================

/** 待办详情提取结果 */
export interface TodoExtractionResult {
  actionItem: string;
  dueTime: string; // ISO 8601 本地时间格式，空字符串表示无截止时间
}

/** 中文数字映射表 */
const CHINESE_NUM_MAP: Record<string, number> = {
  '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5,
  '六': 6, '七': 7, '八': 8, '九': 9, '十': 10,
  '十一': 11, '十二': 12
};

/** 星期几映射表 */
const WEEKDAY_MAP: Record<string, number> = {
  '日': 0, '天': 0,
  '一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6
};

/**
 * 从 TODO 消息中提取主要行动项。
 * 去掉前缀称呼和时间表达，保留核心动作。
 */
export function extractActionItem(content: string): string {
  let text = content.trim();

  // 去掉常见前缀称呼
  const prefixes: string[] = ['@我', '@所有人', '@全体', '请大家', '请你', '麻烦你', '需要你', '麻烦', '请'];
  for (const prefix of prefixes) {
    if (text.startsWith(prefix)) {
      text = text.substring(prefix.length).trim();
    }
  }

  // 去掉开头的冒号
  if (text.startsWith('：') || text.startsWith(':')) {
    text = text.substring(1).trim();
  }

  // R2-2.1.3：去掉显式待办标记前缀（待办提醒/待办事项/待办/TODO/□/- [ ]），
  // 卡片本身已是待办，标题再挂「待办提醒：」是重复噪音。
  text = text.replace(/^(?:【?待办提醒】?|【?待办事项】?|【?待办】?|TODO[:：]?|todo[:：]?|□|- \[ \])\s*[:：]?\s*/, '').trim();

  // 去掉时间表达：日期词（含今晚/明晚/明早/今早）+ 时段 +（数字点|HH:mm）+（半/分）+（之前/前/截止/截至）
  text = text.replace(
    /(今天|明天|后天|今晚|明晚|明早|今早|(?:本|下)?周[一二三四五六日天])(凌晨|上午|早上|中午|下午|晚上)?(?:(?:[一二两三四五六七八九十\d]{1,3})点(?:半|\d{1,2}分)?|\d{1,2}[:：]\d{2})(之前|前|截止|截至)?/g,
    ''
  );

  // 去掉只有日期+截止词的情况（无时间点）
  // 例如："本周五前提交"、"下周一截止"
  text = text.replace(
    /(今天|明天|后天|今晚|明晚|明早|今早|(?:本|下)?周[一二三四五六日天])(之前|前|截止|截至)/g,
    ''
  );

  // 去掉单独的日期词（后面不跟"的"，即时间状语而非名词修饰）
  // 例如："今天提前准备" → 去掉"今天"；"明天的会议时间" → 保留"明天"
  text = text.replace(
    /(今天|明天|后天|今晚|明晚|明早|今早|(?:本|下)?周[一二三四五六日天])(?!的)/g,
    ''
  );

  // 去掉"半小时后"
  text = text.replace(/半小时后/g, '');

  // 去掉开头多余的连接词
  text = text.replace(/^\s*(在|于|要|需要|记得)\s*/, '');
  text = text.trim();

  // 去掉多余的标点（含时间短语被删除后残留的连续逗号）
  text = cleanActionText(text);

  // 截断到 50 字
  if (text.length > 50) {
    text = text.substring(0, 50) + '...';
  }

  return text;
}

/**
 * 行动项文本清洗：去掉地点短语、合并重复标点、去首尾标点。
 * 修复「明天上午10点前」被删除后残留的「，，」双逗号问题。
 */
export function cleanActionText(text: string): string {
  let t = (text ?? '').trim();
  // 去掉「地点X / 在X会议室 / 教学楼B302」等地点短语
  t = t.replace(/地点(在)?[一-龥A-Za-z0-9]+(会议室|教室|办公室|楼)?/g, '');
  t = t.replace(/在[一-龥A-Za-z0-9]{2,12}(会议室|教室|办公室|教学楼[A-Z]?\d{0,3})/g, '');
  // 合并连续重复的中文/英文标点为单个中文逗号
  t = t.replace(/[，,、；;]+/g, '，');
  t = t.replace(/^[：:，,。、；;\s]+/, '').trim();
  t = t.replace(/[，,、；;。.：:]+$/, '').trim();
  return t;
}

/**
 * 提取人物称呼：匹配「姓氏/名字 + 职务称谓」，如 李老师、王经理、张主任。
 * 抽不到返回空字符串，不臆造。
 */
export function extractPerson(content: string): string {
  const match = (content ?? '').match(/[一-龥]{1,2}(老师|经理|主任|部长|科长|组长|工|哥|姐)/);
  return match ? match[0] : '';
}

/**
 * 提取地点：优先「地点X」表述，其次会议室/教室/办公室/教学楼号等固定场所词。
 * 抽不到返回空字符串，不臆造。
 */
export function extractLocation(content: string): string {
  const text: string = content ?? '';
  // 1. 显式「地点X」：优先截到场所词，避免把后面的动作也吞进地点
  const prefWithSuffix = text.match(
    /地点(?:在|[:：])?\s*([一-龥A-Za-z0-9]{1,12}?(?:会议室|教室|办公室|教学楼[A-Z]?\d{0,3}))/);
  if (prefWithSuffix) {
    return prefWithSuffix[1].replace(/^[点分时去到来在于赴往回至]+/, '').trim();
  }
  const withPrefix = text.match(/地点(?:在|[:：])?\s*([^，。；！？,;!?\s]{2,20})/);
  if (withPrefix) {
    return withPrefix[1].replace(/^[点分时去到来在于赴往回至]+/, '').trim();
  }
  // 2. 介词 + 场所词：「九点在图书馆三楼会议室」只取介词后的部分
  const withPrep = text.match(
    /(?:在|于|到)\s*([一-龥A-Za-z0-9]{1,12}?(?:会议室|教室|办公室|教学楼[A-Z]?\d{0,3}))/);
  if (withPrep) {
    return withPrep[1].trim();
  }
  // 3. 房间编号：「在A302提交…」抽 A302，不把前面的时间/动作带上
  const roomCode = text.match(/(?:在|于|到)\s*([A-Za-z]-?\d{2,4})(?![0-9])/);
  if (roomCode) {
    return roomCode[1].trim();
  }
  // 4. 兜底：直接出现的场所词，剥掉左边粘连的时间/动词（如「3点去第一会议室」）
  const place = text.match(/([一-龥A-Za-z0-9]{2,10}(?:会议室|教室|办公室))/);
  if (!place) {
    const building = text.match(/(教学楼[A-Z]?\d{3,4})/);
    return building ? building[1] : '';
  }
  let loc: string = place[1];
  const prepChars: string = '在于到去';
  let lastPrep: number = -1;
  for (let i = 0; i < loc.length; i++) {
    if (prepChars.indexOf(loc.charAt(i)) >= 0) {
      lastPrep = i;
    }
  }
  if (lastPrep >= 0 && lastPrep + 1 < loc.length) {
    loc = loc.substring(lastPrep + 1);
  }
  return loc.replace(/^[点分时去到来在于赴往回至]+/, '').trim();
}

/**
 * 解析中文数字或阿拉伯数字为小时数。
 */
function parseHourNumber(numStr: string): number {
  if (/^\d+$/.test(numStr)) {
    return parseInt(numStr, 10);
  }
  if (CHINESE_NUM_MAP[numStr] !== undefined) {
    return CHINESE_NUM_MAP[numStr];
  }
  return -1;
}

/**
 * 时间解析：从消息中提取相对时间并转换为 ISO 8601 本地时间格式。
 * 以 baseTimestamp（消息原始时间）为计算基准。
 *
 * 支持的日期词：今天、明天、后天、今晚、明晚、明早、今早、本周X、下周X、周X
 * 支持的时间词：凌晨X点、上午X点、下午X点、晚上X点、早上X点、中午X点、X点半、HH:mm
 * 支持中文数字：一至十二（含「两」）
 * 支持24小时制：X点（数字13-23）
 * 支持"半小时后"
 * 无明确时间点但有"截止/截至/X前/X之前"词时，默认当天 23:59:59。
 * 时间表达不明确时返回空字符串，不猜测。
 */
export function extractDueTime(content: string, baseTimestamp: number): string {
  // 基准时间非有限值时兜底当前时刻，避免基准日被解析成 1970/无效日期导致相对日期整体漂移
  const safeBase = Number.isFinite(baseTimestamp) ? baseTimestamp : Date.now();
  const base = new Date(safeBase);

  // ---- 特殊情况：半小时后 ----
  if (content.includes('半小时后')) {
    const target = new Date(safeBase + 30 * 60 * 1000);
    return formatLocalISO(target);
  }

  // ---- 第一步：解析日期偏移 ----
  let dayOffset = -1; // -1 表示未匹配到日期
  let hasWeekday = false;
  let weekdayPrefix = ''; // '', '本', '下'
  let defaultPeriod = ''; // 今晚/明晚/明早/今早 自带的时段

  // 今天/明天/后天 + 今晚/明晚/明早/今早（后者同时提供默认时段）
  if (content.includes('今晚')) {
    dayOffset = 0;
    defaultPeriod = '晚上';
  } else if (content.includes('明晚')) {
    dayOffset = 1;
    defaultPeriod = '晚上';
  } else if (content.includes('明早')) {
    dayOffset = 1;
    defaultPeriod = '早上';
  } else if (content.includes('今早')) {
    dayOffset = 0;
    defaultPeriod = '早上';
  } else if (content.includes('今天')) {
    dayOffset = 0;
  } else if (content.includes('明天')) {
    dayOffset = 1;
  } else if (content.includes('后天')) {
    dayOffset = 2;
  } else {
    // 用正则精确匹配星期：(本|下)?周([一二三四五六日天])
    const weekdayRegex = /(本|下)?周([一二三四五六日天])/;
    const weekdayMatch = content.match(weekdayRegex);
    if (weekdayMatch) {
      weekdayPrefix = weekdayMatch[1] || '';
      const weekdayChar = weekdayMatch[2];
      const targetDay = WEEKDAY_MAP[weekdayChar];
      const currentDay = base.getDay();
      let diff = targetDay - currentDay;

      if (weekdayPrefix === '下') {
        // "下周一" 总是指下一周的对应星期
        diff += 7;
      } else if (weekdayPrefix === '本') {
        // "本周五" 如果本周已过，则不提取（不猜测）
        if (diff < 0) {
          return '';
        }
      } else {
        // 没有"本"或"下"前缀，默认是最近的那个星期
        if (diff <= 0) {
          diff += 7;
        }
      }
      dayOffset = diff;
      hasWeekday = true;
    }
  }

  if (dayOffset < 0) {
    return ''; // 没有明确日期
  }

  // ---- 第二步：解析时间点 ----
  let hour = -1;
  let minute = 0;
  let hasTimePoint = false;

  // 匹配时间：(时段)?(数字)点(半|数字分)? 或 (时段)?HH:mm
  // 支持中文数字（含「两」）、阿拉伯数字、24 小时冒号写法
  const timeRegex = /(凌晨|上午|早上|中午|下午|晚上)?(?:([一二两三四五六七八九十]{1,3}|\d{1,2})点(半|\d{1,2}分)?|(\d{1,2})[:：](\d{2}))/;
  const match = content.match(timeRegex);

  if (match) {
    const period = match[1] || defaultPeriod;
    const isColonFormat: boolean = match[4] !== undefined;
    const hourNum: number = isColonFormat ? parseInt(match[4], 10) : parseHourNumber(match[2]);
    let rawMinute: number = 0;
    if (isColonFormat) {
      rawMinute = parseInt(match[5], 10);
    } else if (match[3] === '半') {
      rawMinute = 30;
    } else if (match[3] && match[3].endsWith('分')) {
      rawMinute = parseInt(match[3].replace('分', ''), 10);
    }

    let validTime: boolean = false;
    if (isColonFormat) {
      validTime = hourNum >= 0 && hourNum <= 23 && rawMinute >= 0 && rawMinute <= 59;
    } else if (period) {
      validTime = hourNum >= 0 && hourNum <= 24 && rawMinute >= 0 && rawMinute <= 59;
    } else {
      validTime = hourNum >= 13 && hourNum <= 23 && rawMinute >= 0 && rawMinute <= 59;
    }

    if (validTime) {
      let finalHour: number = hourNum;
      let extraDayOffset: number = 0;
      if (period) {
        if (period === '晚上') {
          if (hourNum === 12) {
            // 晚上12点 = 次日0点
            finalHour = 0;
            extraDayOffset = 1;
          } else if (hourNum < 12) {
            finalHour = hourNum + 12;
          }
        } else if (period === '下午') {
          if (hourNum < 12) {
            finalHour = hourNum + 12;
          }
        } else if (period === '中午') {
          if (hourNum === 12) {
            finalHour = 12;
          } else if (hourNum < 6) {
            finalHour = hourNum + 12;
          }
        } else if (period === '上午' || period === '早上') {
          if (hourNum === 12) {
            finalHour = 0; // 上午12点 = 当日0点（凌晨），兼容既有冻结口径
          }
        } else if (period === '凌晨') {
          finalHour = hourNum;
        }
      }
      // 冒号写法（16:00 / 09:00）本身是明确的 24 小时时刻；无时段前缀时直接采用
      if (finalHour >= 0 && finalHour <= 23) {
        hour = finalHour;
        minute = rawMinute;
        dayOffset += extraDayOffset;
        hasTimePoint = true;
      }
    }
  }

  // ---- 第三步：确定最终时间 ----
  let targetHour: number;
  let targetMinute: number;
  let targetSecond: number;

  if (hasTimePoint) {
    // 有明确时间点，直接用具体时间（不管有没有"之前"等截止词）
    targetHour = hour;
    targetMinute = minute;
    targetSecond = 0;
  } else {
    // 没有明确时间点，检查是否有截止类表达
    // 方式1：明确的"截止"或"截至"
    // 方式2：日期表达 + "之前"或"前"（用正则精确匹配，避免"提前"等误判）
    let isDeadline = false;

    if (content.includes('截止') || content.includes('截至')) {
      isDeadline = true;
    } else {
      // 精确匹配：日期词后面紧跟"之前"或"前"
      // 例如："本周五前"匹配，"今天要提前"不匹配
      const deadlineRegex = /(今天|明天|后天|今晚|明晚|明早|今早|(?:本|下)?周[一二三四五六日天])(之前|前)/;
      if (deadlineRegex.test(content)) {
        isDeadline = true;
      }
    }

    if (isDeadline) {
      // 有明确日期 + 截止词 → 当天 23:59:59
      targetHour = 23;
      targetMinute = 59;
      targetSecond = 59;
    } else {
      // 没有明确时间点，也没有截止词，不猜测
      return '';
    }
  }

  // ---- 第四步：计算目标时间并格式化 ----
  const target = new Date(base);
  target.setDate(target.getDate() + dayOffset);
  target.setHours(targetHour, targetMinute, targetSecond, 0);

  return formatLocalISO(target);
}

/** 格式化为本地时间语义的 ISO 8601 字符串（无时区后缀） */
function formatLocalISO(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  const hours = String(date.getHours()).padStart(2, '0');
  const minutes = String(date.getMinutes()).padStart(2, '0');
  const seconds = String(date.getSeconds()).padStart(2, '0');
  return `${year}-${month}-${day}T${hours}:${minutes}:${seconds}`;
}

/**
 * 综合提取：从 TODO 消息中提取行动项和截止时间。
 * @param content 消息原文
 * @param baseTimestamp 消息原始时间戳（毫秒）
 */
export function extractTodoDetails(content: string, baseTimestamp: number): TodoExtractionResult {
  return {
    actionItem: extractActionItem(content),
    dueTime: extractDueTime(content, baseTimestamp)
  };
}
