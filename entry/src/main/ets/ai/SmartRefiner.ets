/**
 * SmartRefiner —— 离线规则路径的标题 / 摘要提炼器（纯函数，无外部依赖）
 *
 * 修复「提炼显示原文」问题（项 7）：
 *   - 旧规则路径单句消息 summary 直接置空；TODO 的 actionItem 常近乎原文（截 18 字）；
 *   - 旧 API 路径判定「照搬原文」后整条丢弃，首页卡片 / 详情出现空白、原文或「未命名待办」。
 *
 * 本模块职责：
 *   1. 归一化与「是否照搬原文」判定（从 AIExtractService 迁出，规则同既有 A/B/C 判据）；
 *   2. 清洗噪音：【群名】前缀、@提及、发送者自报前缀、客套/语气词、时间与地点短语；
 *   3. 抽「动作动词 + 宾语」作为核心；抽不到则用「类别词 + 关键事实」组合；
 *   4. 标题 ≤16 字、摘要 ≤40 字，任何结果都非空、非原文照搬。
 *
 * 依赖方向：SmartRefiner → EntityExtractor（只读类型），EntityExtractor 不反向引用，无循环依赖。
 */

import { IntelligenceCategory } from '../models/IntelligenceItem';
import { EntityItem } from './EntityExtractor';

const TITLE_MAX: number = 16;
const SUMMARY_MAX: number = 40;

// ==================== 归一化与照搬判定（迁出自 AIExtractService） ====================

/**
 * 归一化用于「是否照搬」判定：去空白、去标点、去大小写差异。
 * 中文场景下「是否同一句话」用去标点后的子串关系判断即可，不需要分词或编辑距离。
 */
export function normalizeForCompare(s: string): string {
  return (s ?? '')
    .replace(/\s+/g, '')
    .replace(/[，。！？、；：""''（）()【】\[\]…—\-~·,.!?;:'"]/g, '')
    .toLowerCase();
}

/**
 * 是否疑似把原文搬了过来。
 *
 * 判据（任一成立即算搬运）：
 *   A. 归一化后与原文完全相同；
 *   B. 提炼文本是原文的连续子串，长度 >= 12 且覆盖原文 >= 60%；
 *   C. 原文整体出现在提炼文本里，且提炼文本只比原文多出 <= 8 个字符。
 */
export function isLikelyCopy(extracted: string, raw: string): boolean {
  const t: string = normalizeForCompare(extracted);
  const r: string = normalizeForCompare(raw);
  if (t.length === 0 || r.length === 0) {
    return false;
  }
  if (t === r) {
    return true;
  }
  // B：提炼文本被原文包含
  if (t.length >= 12 && r.indexOf(t) >= 0 && t.length * 100 / r.length >= 60) {
    return true;
  }
  // C：原文被提炼文本包含（模型把整条消息 + 前缀一起抄了）
  if (r.length >= 8 && t.indexOf(r) >= 0 && t.length - r.length <= 8) {
    return true;
  }
  return false;
}

// ==================== 清洗规则 ====================

/** 客套 / 语气 / 指令套语（出现即剥离；按长度从长到短替换，避免短词先吃掉长词） */
const POLITE_WORDS: string[] = [
  '收到请回复', '请准时参加', '各位同学', '请回复', '请确认', '大家', '各位', '同学们',
  '注意', '记得', '务必', '麻烦', '一下', '通知', '谢谢', '请'
];

/** 日期 + 时段 +（数字点|HH:mm）+（半/分）+（之前/前） */
const RE_TIME_FULL: RegExp = /(今天|明天|后天|今晚|明晚|明早|今早|(?:本|下)?周[一二三四五六日天])(凌晨|上午|早上|中午|下午|晚上)?(?:(?:[一二两三四五六七八九十\d]{1,3})点(?:半|\d{1,2}分)?|\d{1,2}[:：]\d{2})(?:之前|前)?/g;
/** 只有日期 + 截止词（无时间点），如「本周五前提交」 */
const RE_DATE_DEADLINE: RegExp = /(今天|明天|后天|今晚|明晚|明早|今早|(?:本|下)?周[一二三四五六日天])(?:之前|前)/g;
/** 单独日期词（后面不跟「的」，即时间状语而非名词修饰） */
const RE_DATE_WORD: RegExp = /(今天|明天|后天|今晚|明晚|明早|今早|(?:本|下)?周[一二三四五六日天])(?!的)/g;

/** 地点前缀短语：地点X / 在X会议室 / 在A302（截到场所词，避免贪婪吞掉后面的动作） */
const RE_LOC_PREFIX_SUFFIX: RegExp = /地点(?:在|[:：])?\s*[一-龥A-Za-z0-9]{1,12}?(?:会议室|教室|办公室|教学楼[A-Z]?\d{0,3})/g;
const RE_LOC_PREFIX: RegExp = /地点(?:在|[:：])?\s*[^\s，。；！？,;!?]{2,16}/g;
const RE_LOC_IN: RegExp = /(?:在|于|到)\s*[一-龥A-Za-z0-9]{1,12}?(?:会议室|教室|办公室|教学楼[A-Z]?\d{0,3})/g;
const RE_ROOM_CODE: RegExp = /(?:在|于|到)\s*[A-Za-z]-?\d{2,4}(?![0-9])/g;

/** 【群名】前缀 */
const RE_GROUP_PREFIX: RegExp = /^【[^】]*】\s*/;
/** 发送者自报前缀：句首「张三：」「Zhang: 」「学习委员 王芳：」；时间冒号由 isValidSenderPrefix 排除 */
const RE_SENDER_PREFIX: RegExp = /^([一-龥A-Za-z_][一-龥A-Za-z0-9_]{0,7}(?:\s+[一-龥A-Za-z][一-龥A-Za-z0-9_]{0,5})?)[：:]\s*/;
/** @提及 */
const RE_MENTION: RegExp = /@[^\s@，。！？、：:]+/g;

/** 动作动词表（按长度从长到短，避免「开」先吃掉「开会」） */
const ACTION_VERBS: string[] = [
  '提交', '上交', '报名', '参加', '准备', '完成', '复习', '预习', '整理', '处理', '安排',
  '领取', '缴纳', '缴费', '打印', '上传', '投稿', '填写', '确认', '预约', '申请', '签到',
  '打卡', '开班会', '开会', '集合', '测试', '考试', '答辩', '汇报', '讨论', '联系', '打扫', '布置',
  '核对', '修改', '补交', '交', '开', '填', '写', '背', '带', '领', '买', '还', '发', '取', '寄'
];

/** 动词命中位置 */
interface VerbHit {
  pos: number;
  verb: string;
}

/** 动词后不能紧跟的名词化后缀（「完成情况」「提交材料清单」不是动作） */
const NOMINAL_TAIL: string[] = ['情况', '事项', '人数', '流程', '清单', '状态', '进度', '结果'];

/** 昵称前缀合法性：排除时间句（下周三下午16）与纯数字 */
function isValidSenderPrefix(name: string): boolean {
  if (name.length === 0 || /^\d+$/.test(name)) {
    return false;
  }
  const hints: string[] = ['今天', '明天', '后天', '今晚', '明晚', '周', '点', '上午', '下午', '中午', '晚上', '截止'];
  for (const h of hints) {
    if (name.indexOf(h) >= 0) {
      return false;
    }
  }
  return true;
}

/** 截断并加省略号（按字符数，中文按字计） */
function clampText(text: string, max: number): string {
  if (text.length <= max) {
    return text;
  }
  return text.substring(0, max) + '…';
}

/** 前缀片段是否含动作动词（含动词的「XXX：」不按发送者前缀剥离，避免误吃动作） */
function prefixHasVerb(prefix: string): boolean {
  // 「报名表」「申请表」这类名词里虽然含动作字，但不构成动词前置，不能挡住「报名表提交 → 提交报名表」的语序还原
  let text: string = prefix;
  const nounWords: string[] = ['报名表', '报名单', '报名费', '申请表', '申请单', '缴费单', '考试费', '打印店', '会议室'];
  for (const w of nounWords) {
    text = text.split(w).join('');
  }
  for (const verb of ACTION_VERBS) {
    if (text.indexOf(verb) >= 0) {
      return true;
    }
  }
  return false;
}

/** 清洗正文：剥离群名前缀、发送者前缀、@提及、时间、地点与客套套语，合并残留标点 */
function cleanForRefine(raw: string): string {
  let text: string = raw === undefined || raw === null ? '' : raw.trim();
  if (text.length === 0) {
    return '';
  }

  text = text.replace(RE_GROUP_PREFIX, '');
  // 发送者前缀仅在不含动作动词时剥离（如「交作业：…」不能被当成发送者前缀吃掉）
  const senderMatch: RegExpExecArray | null = RE_SENDER_PREFIX.exec(text);
  if (senderMatch !== null && isValidSenderPrefix(senderMatch[1]) && !prefixHasVerb(senderMatch[1])) {
    text = text.substring(senderMatch[0].length);
  }
  text = text.replace(RE_MENTION, '');
  text = text.replace(RE_TIME_FULL, '');
  text = text.replace(RE_DATE_DEADLINE, '');
  text = text.replace(RE_DATE_WORD, '');
  text = text.replace(RE_LOC_PREFIX_SUFFIX, '');
  text = text.replace(RE_LOC_PREFIX, '');
  text = text.replace(RE_LOC_IN, '');
  text = text.replace(RE_ROOM_CODE, '');
  // 时间/地点剥离后残留的介词：「请在明天下午三点之前提交」→「在提交」→「提交」
  text = text.replace(/在(提交|参加|准备|完成|处理|整理|报名|开会|开班会|缴纳|领取|填写|打印|上传)/g, '$1');

  for (const word of POLITE_WORDS) {
    if (text.indexOf(word) >= 0) {
      text = text.split(word).join('');
    }
  }

  // 合并连续重复标点，去首尾标点
  text = text.replace(/[，,、；;]+/g, '，');
  text = text.replace(/^[：:，,。、；;\s]+/, '').trim();
  text = text.replace(/[，,、；;。.：:]+$/, '').trim();
  text = text.replace(/\s+/g, '');
  return text;
}

/** 扫描清洗后文本中的动作动词（长词优先，跳过「的」修饰、名词化后缀与已完成态） */
function collectVerbHits(text: string): VerbHit[] {
  const hits: VerbHit[] = [];
  let i: number = 0;
  while (i < text.length) {
    let matched: boolean = false;
    for (const verb of ACTION_VERBS) {
      if (!text.startsWith(verb, i)) {
        continue;
      }
      const before: string = i > 0 ? text.charAt(i - 1) : '';
      const afterIdx: number = i + verb.length;
      const after: string = afterIdx < text.length ? text.charAt(afterIdx) : '';
      const prefix2: string = text.substring(Math.max(0, i - 2), i);
      const tail2: string = text.substring(afterIdx, afterIdx + 2);
      const nounLike: boolean = (verb === '报名' || verb === '申请' || verb === '考试' ||
        verb === '缴费' || verb === '打印' || verb === '预约') &&
        after.length > 0 && '表单册费号码书店'.indexOf(after) >= 0;
      const valid: boolean =
        before !== '的' && after !== '的' &&
        before !== '已' && prefix2 !== '已经' && after !== '已' && after !== '了' &&
        !nounLike &&
        !(verb === '交' && after.length > 0 && '通流叉换往替界友易'.indexOf(after) >= 0) &&
        NOMINAL_TAIL.indexOf(tail2) < 0;
      if (valid) {
        hits.push({ pos: i, verb: verb });
      }
      i = afterIdx;
      matched = true;
      break;
    }
    if (!matched) {
      i++;
    }
  }
  return hits;
}

/** 把「把/将 + 宾语 + 动词」或「宾语 + 动词」还原为「动词 + 宾语」 */
function normalizeVerbObjectOrder(clause: string, hits: VerbHit[]): string {
  const baMatch: RegExpExecArray | null =
    /^(?:把|将)([^，,]{1,12}?)(提交|上交|完成|整理|填写|打印|上传|领取|缴纳|交|写|带|买|还|发)$/.exec(clause);
  if (baMatch !== null && !prefixHasVerb(baMatch[1])) {
    return baMatch[2] + baMatch[1];
  }
  if (hits.length === 1) {
    const hit: VerbHit = hits[0];
    const prefix: string = clause.substring(0, hit.pos);
    const isAtEnd: boolean = hit.pos + hit.verb.length === clause.length;
    const startsWithAdverb: boolean =
      /(提前|及时|尽快|先|再|马上|立刻|关于|针对|为了|需要|应该|必须|可以|能够|点|分|上午|下午|中午|晚上|早上|凌晨|今天|明天|后天|周)/.test(prefix) ||
      /^[要得能]/.test(prefix);
    if (isAtEnd && prefix.length >= 2 && prefix.length <= 12 && !startsWithAdverb && !prefixHasVerb(prefix)) {
      return hit.verb + prefix;
    }
  }
  return clause;
}

/**
 * 从清洗后文本中抽取「动作 + 宾语」短语；抽不到返回空串。
 * 架构 B 重写：不再只从动词处截 8 字（那会把宾语前置的「报名表提交」截成「提交」），
 * 改为按分句取完整动作短语，必要时还原动宾顺序，超长才截断。
 */
export function extractActionPhrase(text: string): string {
  const cleaned: string = (text ?? '').trim();
  if (cleaned.length === 0) {
    return '';
  }
  const clauses: string[] = cleaned.split(/[，,、；;。.！!？?：:\n]+/);
  let chosen: string = '';
  let chosenHits: VerbHit[] = [];
  for (const rawClause of clauses) {
    let clause: string = rawClause.trim();
    clause = clause.replace(/^(?:然后|接着|并且|并|再|先|要|需要|记得|务必|麻烦|赶紧|尽快|及时|马上|立刻|抓紧)+/, '');
    clause = clause.replace(/[吧啊呀哦呢哈]+$/, '').trim();
    if (clause.length === 0) {
      continue;
    }
    const hits: VerbHit[] = collectVerbHits(clause);
    if (hits.length > 0) {
      chosen = clause;
      chosenHits = hits;
      break;
    }
  }
  if (chosen.length === 0) {
    return '';
  }
  const normalized: string = normalizeVerbObjectOrder(chosen, chosenHits);
  if (normalized.length <= TITLE_MAX) {
    return normalized;
  }
  const mainHit: VerbHit = chosenHits[0];
  if (mainHit.pos === 0) {
    return clampText(normalized, TITLE_MAX);
  }
  const fromVerb: string = normalized.substring(mainHit.pos);
  return clampText(fromVerb.length >= 2 ? fromVerb : normalized, TITLE_MAX);
}

/** 类别词标签：用于「类别词 + 关键事实」兜底标题 */
function categoryLabel(category: IntelligenceCategory): string {
  if (category === IntelligenceCategory.TODO) {
    return '待办';
  }
  if (category === IntelligenceCategory.IMPORTANT) {
    return '重要通知';
  }
  if (category === IntelligenceCategory.MENTION_ME) {
    return '@我的消息';
  }
  return '群消息';
}

/** ISO 本地时间 → 短标签 `MM-DD HH:mm`；非法或空串返回空串，不臆造 */
function shortDue(iso: string): string {
  if (iso === undefined || iso === null || iso.trim().length === 0) {
    return '';
  }
  const m: RegExpExecArray | null = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/.exec(iso.trim());
  if (m === null) {
    return '';
  }
  return `${m[2]}-${m[3]} ${m[4]}:${m[5]}`;
}

/** 按类型挑选实体标签文本，最多 count 个；用于摘要补充事实 */
function pickEntities(entities: EntityItem[], types: string[], count: number): string[] {
  const out: string[] = [];
  for (const e of entities) {
    if (out.length >= count) {
      break;
    }
    let hit: boolean = false;
    for (const t of types) {
      if (e.type === t) {
        hit = true;
        break;
      }
    }
    if (hit && e.text.trim().length > 0) {
      out.push(e.text.trim());
    }
  }
  return out;
}

/** 事实去重：归一化后完全相同，或互相包含（如「班会」与「开班会」）则视为重复 */
function factExists(facts: string[], text: string): boolean {
  const nText: string = normalizeForCompare(text);
  if (nText.length === 0) {
    return false;
  }
  for (const f of facts) {
    const nFact: string = normalizeForCompare(f);
    if (nFact === nText) {
      return true;
    }
    if (nText.length >= 2 && (nFact.indexOf(nText) >= 0 || nText.indexOf(nFact) >= 0)) {
      return true;
    }
  }
  return false;
}

// ==================== 对外提炼 API ====================

/**
 * 提炼标题：≤16 字、非空、非原文照搬。
 *
 * 步骤：清洗噪音 → 抽「动作 + 宾语」；若抽不到或与原文高度重合，
 * 组合「类别词 + 关键事实」（如 `待办·明天15:00` / `重要通知·三教201` / `@我的消息·张三`）；
 * 最终兜底 `待办事项` / `群消息`，严禁返回空串。
 */
export function refineTitle(raw: string, category: IntelligenceCategory,
  dueTime: string, location: string): string {
  const cleaned: string = cleanForRefine(raw);
  const action: string = extractActionPhrase(cleaned);
  if (action.length > 0 && !isLikelyCopy(action, raw)) {
    return clampText(action, TITLE_MAX);
  }

  const facts: string[] = [];
  const due: string = shortDue(dueTime);
  if (due.length > 0) {
    facts.push(due);
  }
  const loc: string = location.trim();
  if (loc.length > 0) {
    facts.push(loc);
  }
  if (facts.length > 0) {
    return clampText(`${categoryLabel(category)}·${facts.join('·')}`, TITLE_MAX);
  }

  return category === IntelligenceCategory.TODO ? '待办事项' : '群消息';
}

/**
 * 提炼摘要：始终非空、非原文照搬、≤40 字。
 *
 * 优先用结构化事实合成（动作 / 时间 / 地点 / 人物 / 活动·课程·物品实体，以 ` · ` 连接）；
 * 无事实时退回清洗后的短语（须通过照搬判定）；最后按类别给通用兜底句。
 * 不直接截原文前 N 字冒充摘要。
 */
export function refineSummary(raw: string, category: IntelligenceCategory,
  dueTime: string, location: string, person: string, entities: EntityItem[]): string {
  const cleaned: string = cleanForRefine(raw);
  const action: string = extractActionPhrase(cleaned);
  const facts: string[] = [];

  if (action.length > 0 && !isLikelyCopy(action, raw)) {
    facts.push(action);
  }
  const due: string = shortDue(dueTime);
  if (due.length > 0) {
    facts.push(due);
  }
  const loc: string = location.trim();
  if (loc.length > 0) {
    facts.push(loc);
  }
  // 人物只作为已有事实的补充，不能单独当摘要（否则 fallback sender 会把摘要短路成一个人名）
  const per: string = person.trim();
  if (per.length > 0 && facts.length > 0 && !factExists(facts, per)) {
    facts.push(per);
  }
  const extra: string[] = pickEntities(entities, ['activity', 'course', 'item'], 3);
  for (const e of extra) {
    if (!factExists(facts, e)) {
      facts.push(e);
    }
  }

  if (facts.length > 0) {
    const out: string = facts.join(' · ');
    if (!isLikelyCopy(out, raw)) {
      return clampText(out, SUMMARY_MAX);
    }
  }

  if (cleaned.length > 0 && !isLikelyCopy(cleaned, raw)) {
    return clampText(cleaned, SUMMARY_MAX);
  }

  return category === IntelligenceCategory.TODO ? '收到一条待办提醒' : '收到一条群消息';
}
