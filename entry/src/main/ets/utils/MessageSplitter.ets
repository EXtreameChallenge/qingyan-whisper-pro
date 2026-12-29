/**
 * TASK-05（项5）：多消息拆条纯函数（端侧、无网络、无状态）。
 *
 * 调研报告：R3 §四（多消息批量解析算法）、R2 §D6（一次性粘贴多条信息处理）。
 *
 * 覆盖格式：
 *   ① `[2026-12-17 10:30:15] 张三：内容` / `[2026/12/17 10:30] 张三: 内容`
 *   ② `2026-12-17 10:30(:15)? 张三：内容`（句首无方括号时间戳）
 *   ③ `张三 10:30(:15)?` 整行无冒号，下一行起为内容
 *   ④ `张三：内容`（姓名/昵称 1~12 字，不含空格与标点，且不在停用词表）→ 新消息
 *   ⑤ 无任何头部时纯多行，每行一条
 *   ⑥ 序号前缀 `1.` `1、` `①-⑩` `- [ ]` `-` `*` 剥离后作为内容
 *   ⑦ 分隔线（≥5 个 - – — _ =）与空行丢弃
 *   ⑧ 有头部时，后续非头部行作为换行续行追加到当前消息内容
 *   ⑨ BOM / CRLF 归一化
 *   ⑩ 输出条数上限 50：超出部分合并到第 50 条（不静默丢正文）；每条 content trim，空内容条目丢弃
 *
 * 回归约束：单条普通消息（如「明天下午3点在三教201开班会」）不得被错误拆成多头部。
 *
 * ArkTS 严格模式：无 any、无对象解构/展开、无 for..in；对象字面量均带显式类型。
 */

/** 拆分后的一条消息 */
export interface SplitMessage {
  /** 发送者昵称；识别不到时为空串 */
  sender: string;
  /** 原文头部时间戳文本；识别不到时为空串 */
  time: string;
  /** 消息正文（已 trim，续行以 \n 连接） */
  content: string;
}

/** 头部解析中间结果（模块内部使用，不导出） */
interface ParsedHeader {
  sender: string;
  time: string;
  content: string;
}

/** 单批输出条数上限：超出后合并到最后一条，避免静默丢内容 */
const MAX_MESSAGES: number = 50;

/**
 * 昵称停用词表：命中这些词时不视为「发送者：内容」头部，
 * 避免把「注意：…」「通知：…」这类说明性行误判成一条独立聊天消息。
 */
const STOP_WORDS: string[] = [
  '注意', '提示', '备注', '时间', '地点', '要求', '截止', '说明',
  '通知', '提醒', '例如', '比如', '格式', '主题', '内容',
  '公告', '竞赛通知', '重要通知', '紧急通知', '温馨提示', '会议通知'
];

/** 昵称里不应出现的时间/公告特征词（防止把「下周三下午16:00」当成发送人） */
const SENDER_TIME_HINTS: string[] = [
  '今天', '明天', '后天', '今晚', '明晚', '明早', '周', '星期',
  '点', '上午', '下午', '中午', '晚上', '早上', '凌晨', '截止', '截至'
];

/** 分隔线：整行由 ≥5 个 - – — _ = 组成（允许首尾空白） */
const RE_SEPARATOR: RegExp = /^\s*[-–—_=]{5,}\s*$/;

/** ① 方括号时间头：[YYYY-MM-DD HH:mm:ss] / [YYYY/MM/DD HH:mm] */
const RE_BRACKET_TIME: RegExp = /^\[(\d{4}[-/]\d{1,2}[-/]\d{1,2}(?:\s+\d{1,2}:\d{1,2}(?::\d{1,2})?)?)\]\s*/;

/** ② 句首无括号时间戳：YYYY-MM-DD HH:mm:ss */
const RE_PLAIN_TIME: RegExp = /^(\d{4}[-/]\d{1,2}[-/]\d{1,2}\s+\d{1,2}:\d{1,2}(?::\d{1,2})?)\s*/;

/** ③ 昵称 + 时分（整行无冒号，内容在下一行） */
const RE_NICK_TIME: RegExp = /^([一-龥A-Za-z0-9_]{1,12})\s+(\d{1,2}:\d{1,2}(?::\d{1,2})?)\s*$/;

/** ④ 昵称：内容（昵称 1~12 字；允许「学习委员 王芳」这种带一个空格的昵称，第二段不能是纯数字） */
const RE_NICK_COLON: RegExp = /^([一-龥A-Za-z0-9_]{1,8}(?:\s+[一-龥A-Za-z][一-龥A-Za-z0-9_]{0,5})?)\s*[：:]\s*/;

/** ⑥ 序号 / 待办前缀：1. 1、 1) ①-⑩ - [ ] - * */
const RE_BULLET: RegExp = /^(?:\d{1,2}[.、)]|[①②③④⑤⑥⑦⑧⑨⑩]|[-*]\s*(?:\[ \])?)\s*/;

/**
 * 剥离行首序号 / 待办前缀，返回 trim 后的正文。
 * 单独导出，供 ohosTest 规则测试直接覆盖。
 */
export function stripBullet(line: string): string {
  if (line === null || line === undefined) {
    return '';
  }
  return line.replace(RE_BULLET, '').trim();
}

/**
 * 判断整行是否为分隔线（≥5 个 - – — _ =）。
 * 单独导出，供测试直接覆盖。
 */
export function isSeparatorLine(line: string): boolean {
  if (line === null || line === undefined) {
    return false;
  }
  return RE_SEPARATOR.test(line);
}

/** 停用词判定：昵称命中词表时不构成发送者头部 */
export function isStopWord(word: string): boolean {
  for (let i = 0; i < STOP_WORDS.length; i++) {
    if (word === STOP_WORDS[i]) {
      return true;
    }
  }
  return false;
}

/** 发送人昵称合法性：排除停用词、纯数字、时间句片段与公告标签 */
export function isValidSenderName(name: string): boolean {
  const candidate: string = (name ?? '').trim();
  if (candidate.length === 0 || candidate.length > 12) {
    return false;
  }
  if (isStopWord(candidate) || /^\d+$/.test(candidate)) {
    return false;
  }
  if (candidate.indexOf('：') >= 0 || candidate.indexOf(':') >= 0) {
    return false;
  }
  for (let i = 0; i < SENDER_TIME_HINTS.length; i++) {
    if (candidate.indexOf(SENDER_TIME_HINTS[i]) >= 0) {
      return false;
    }
  }
  return true;
}

/**
 * 从一段消息正文中解析发送人（无状态，供通知入口复用，避免与拆条规则漂移）。
 * 支持「【群名】张三：…」「[时间] 张三：…」「学习委员 王芳：…」；
 * 停用词、时间冒号（16:00）、公告前缀一律返回空串，不臆造发送人。
 */
export function parseSenderName(content: string): string {
  if (content === null || content === undefined) {
    return '';
  }
  let text: string = content.trim();
  if (text.length === 0) {
    return '';
  }
  const bracket: RegExpMatchArray | null = text.match(RE_BRACKET_TIME);
  if (bracket !== null) {
    text = text.substring(bracket[0].length);
  } else {
    const plain: RegExpMatchArray | null = text.match(RE_PLAIN_TIME);
    if (plain !== null) {
      text = text.substring(plain[0].length);
    }
  }
  text = text.replace(/^【[^】]{1,20}】\s*/, '');
  if (/^\d{1,2}[:：]\d{2}/.test(text)) {
    return '';
  }
  const nickColon: RegExpMatchArray | null = text.match(RE_NICK_COLON);
  if (nickColon !== null && isValidSenderName(nickColon[1])) {
    return nickColon[1].trim();
  }
  return '';
}

/**
 * 解析一行是否为消息头部。命中返回 ParsedHeader；否则返回 null（按纯行 / 续行处理）。
 * 优先级：方括号时间头 → 句首时间戳 → 昵称+时分 → 昵称：内容。
 */
function parseHeader(line: string): ParsedHeader | null {
  let rest: string = line;
  let time: string = '';

  const bracket: RegExpMatchArray | null = rest.match(RE_BRACKET_TIME);
  if (bracket !== null) {
    time = bracket[1];
    rest = rest.substring(bracket[0].length);
  } else {
    const plain: RegExpMatchArray | null = rest.match(RE_PLAIN_TIME);
    if (plain !== null) {
      time = plain[1];
      rest = rest.substring(plain[0].length);
    }
  }

  // ① / ②：已识别到时间头，再找昵称冒号
  if (time.length > 0) {
    const nickColon: RegExpMatchArray | null = rest.match(RE_NICK_COLON);
    if (nickColon !== null && isValidSenderName(nickColon[1])) {
      const header: ParsedHeader = {
        sender: nickColon[1].trim(),
        time: time,
        content: rest.substring(nickColon[0].length).trim()
      };
      return header;
    }
    // 时间头存在但无昵称冒号：按纯时间行处理，正文剥离序号前缀
    const header: ParsedHeader = {
      sender: '',
      time: time,
      content: stripBullet(rest)
    };
    return header;
  }

  // ③ 昵称 + 时分，整行无冒号，内容在下一行
  const nickTime: RegExpMatchArray | null = rest.match(RE_NICK_TIME);
  if (nickTime !== null && isValidSenderName(nickTime[1])) {
    const header: ParsedHeader = {
      sender: nickTime[1],
      time: nickTime[2],
      content: ''
    };
    return header;
  }

  // ④ 昵称：内容
  const nickColon: RegExpMatchArray | null = rest.match(RE_NICK_COLON);
  if (nickColon !== null && isValidSenderName(nickColon[1])) {
    const header: ParsedHeader = {
      sender: nickColon[1].trim(),
      time: '',
      content: rest.substring(nickColon[0].length).trim()
    };
    return header;
  }

  return null;
}

/**
 * 落盘一条消息：空内容丢弃；超过 50 条上限时合并到最后一条。
 */
function pushMessage(out: SplitMessage[], msg: SplitMessage): void {
  const content: string = msg.content.trim();
  if (content.length === 0) {
    return;
  }
  if (out.length < MAX_MESSAGES) {
    const entry: SplitMessage = {
      sender: msg.sender,
      time: msg.time,
      content: content
    };
    out.push(entry);
  } else {
    // 超限合并：正文不静默丢弃；超长截断由入库链路按 CLIP_MAX_LENGTH 口径处理
    out[out.length - 1].content = out[out.length - 1].content + '\n' + content;
  }
}

/**
 * 把一段粘贴/分享文本拆成独立消息列表。
 *
 * @param raw 原始文本（可能含 BOM、CRLF、混排序号与分隔线）
 * @returns 拆分后的消息数组；无有效内容时返回空数组
 */
export function splitMessages(raw: string): SplitMessage[] {
  const out: SplitMessage[] = [];
  if (raw === null || raw === undefined) {
    return out;
  }

  // ⑨ BOM 归一化：去除开头 BOM 字符；CRLF / 旧 CR 统一为 \n
  let normalized: string = raw;
  if (normalized.length > 0 && normalized.charCodeAt(0) === 0xFEFF) {
    normalized = normalized.substring(1);
  }
  normalized = normalized.replace(/\r\n?/g, '\n');
  const lines: string[] = normalized.split('\n');

  let current: SplitMessage | null = null;
  // 是否已出现过消息头部（时间/昵称格式）。没出现过头部时按「纯多行 = 每行一条」拆；
  // 出现过头部后，后续无头部的行才是上一条消息的续行。
  let headerSeen: boolean = false;

  for (let i = 0; i < lines.length; i++) {
    const trimmed: string = lines[i].trim();
    // ⑦ 空行与分隔线丢弃
    if (trimmed.length === 0) {
      continue;
    }
    if (isSeparatorLine(lines[i])) {
      continue;
    }

    const header: ParsedHeader | null = parseHeader(trimmed);
    if (header !== null) {
      // 新消息起点：先落盘上一条
      if (current !== null) {
        pushMessage(out, current);
      }
      current = {
        sender: header.sender,
        time: header.time,
        content: header.content
      };
      headerSeen = true;
    } else {
      // ⑤ 尚未出现任何头部：纯多行，每行独立一条；⑧ 已有头部：作为换行续行追加
      const body: string = stripBullet(trimmed);
      if (body.length === 0) {
        continue;
      }
      if (headerSeen && current !== null) {
        current.content = current.content + '\n' + body;
      } else {
        if (current !== null) {
          pushMessage(out, current);
        }
        current = { sender: '', time: '', content: body };
      }
    }
  }

  if (current !== null) {
    pushMessage(out, current);
  }
  return out;
}
