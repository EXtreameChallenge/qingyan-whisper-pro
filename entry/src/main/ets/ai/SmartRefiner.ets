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
  '收到请回复', '请准时参加', '请回复', '请确认', '大家', '各位', '同学们',
  '记得', '务必', '麻烦', '一下', '通知', '谢谢', '请'
];

/** 日期 + 时段 + 数字点 + （半/分）+ （之前/前/截止/截至） */
const RE_TIME_FULL: RegExp = /(今天|明天|后天|(?:本|下)?周[一二三四五六日天])(凌晨|上午|早上|中午|下午|晚上)?([一二三四五六七八九十\d]{1,3})点(半|\d{1,2}分)?(之前|前|截止|截至)?/g;
/** 只有日期 + 截止词（无时间点），如「本周五前提交」 */
const RE_DATE_DEADLINE: RegExp = /(今天|明天|后天|(?:本|下)?周[一二三四五六日天])(之前|前|截止|截至)/g;
/** 单独日期词（后面不跟「的」，即时间状语而非名词修饰） */
const RE_DATE_WORD: RegExp = /(今天|明天|后天|(?:本|下)?周[一二三四五六日天])(?!的)/g;

/** 地点前缀短语：地点X / 在X会议室 / 教学楼B302 */
const RE_LOC_PREFIX: RegExp = /地点(在)?[一-龥A-Za-z0-9]+(会议室|教室|办公室|楼)?/g;
const RE_LOC_IN: RegExp = /在[一-龥A-Za-z0-9]{2,12}(会议室|教室|办公室|教学楼[A-Z]?\d{0,3})/g;

/** 【群名】前缀 */
const RE_GROUP_PREFIX: RegExp = /^【[^】]*】\s*/;
/** 发送者自报前缀：句首「张三：」「Zhang: 」 */
const RE_SENDER_PREFIX: RegExp = /^[一-龥A-Za-z0-9_]{1,8}[：:]\s*/;
/** @提及 */
const RE_MENTION: RegExp = /@[^\s@，。！？、：:]+/g;

/** 动作动词表（按长度从长到短，避免「开」先吃掉「开会」） */
const ACTION_VERBS: string[] = [
  '提交', '上交', '参加', '报名', '准备', '完成', '复习', '领取', '缴纳',
  '打印', '上传', '投稿', '开会', '集合', '测试', '考试', '答辩', '汇报',
  '讨论', '联系', '填写', '交', '开', '填', '写', '背', '带', '领', '买', '还', '发'
];

/** 截断并加省略号（按字符数，中文按字计） */
function clampText(text: string, max: number): string {
  if (text.length <= max) {
    return text;
  }
  return text.substring(0, max) + '…';
}

/** 前缀片段是否含动作动词（含动词的「XXX：」不按发送者前缀剥离，避免误吃动作） */
function prefixHasVerb(prefix: string): boolean {
  for (const verb of ACTION_VERBS) {
    if (prefix.indexOf(verb) >= 0) {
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
  if (senderMatch !== null && !prefixHasVerb(senderMatch[0])) {
    text = text.substring(senderMatch[0].length);
  }
  text = text.replace(RE_MENTION, '');
  text = text.replace(RE_TIME_FULL, '');
  text = text.replace(RE_DATE_DEADLINE, '');
  text = text.replace(RE_DATE_WORD, '');
  text = text.replace(RE_LOC_PREFIX, '');
  text = text.replace(RE_LOC_IN, '');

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

/** 从清洗后文本中抽取「动作动词 + 宾语」短语；抽不到返回空串 */
function extractActionPhrase(text: string): string {
  if (text.length === 0) {
    return '';
  }
  let bestPos: number = -1;
  let bestVerb: string = '';
  for (const verb of ACTION_VERBS) {
    const pos: number = text.indexOf(verb);
    if (pos < 0) {
      continue;
    }
    if (bestPos < 0 || pos < bestPos || (pos === bestPos && verb.length > bestVerb.length)) {
      bestPos = pos;
      bestVerb = verb;
    }
  }
  if (bestPos < 0) {
    return '';
  }

  // 动词后取到标点 / 空白为止，最多 8 字宾语
  const rest: string = text.substring(bestPos);
  const stopMatch: RegExpExecArray | null = /[，,、；;。.：:！!?？\s]/.exec(rest);
  const end: number = stopMatch !== null ? stopMatch.index : rest.length;
  const phrase: string = rest.substring(0, Math.min(end, 8));
  return phrase.trim();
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
  const per: string = person.trim();
  if (per.length > 0) {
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
