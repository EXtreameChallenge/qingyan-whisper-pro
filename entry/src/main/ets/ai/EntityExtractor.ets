/**
 * EntityExtractor —— 离线规则实体提取器（纯函数，无外部依赖）
 *
 * 对应调研 R3 §5.2：在既有 due_time / location / person 列之外，
 * 把规则可识别的实体统一序列化为 JSON 写入 intelligence_item.entities。
 *
 * 实体类型与中文标签：
 *   datetime 时间 | location 地点 | person 人物 | org 机构 | course 课程 |
 *   money 金额 | phone 电话 | email 邮箱 | url 链接 | file 文件 |
 *   activity 活动/考试 | item 物品
 *
 * 边界：
 *   - 纯规则提取，不上云；抽不到不臆造；
 *   - 每类最多 3~4 个，按类型分组、出现顺序排序，type+text 去重；
 *   - 本文件不 import 任何业务服务，避免循环依赖。
 */

/** 实体条目：type 为机器可读类型，label 为中文展示标签，text 为原文片段 */
export interface EntityItem {
  type: string;
  label: string;
  text: string;
}

/** 类型 → 中文标签映射（与 R3 §5.2 一致） */
const TYPE_LABELS: Record<string, string> = {
  'datetime': '时间',
  'location': '地点',
  'person': '人物',
  'org': '机构',
  'course': '课程',
  'money': '金额',
  'phone': '电话',
  'email': '邮箱',
  'url': '链接',
  'file': '文件',
  'activity': '活动/考试',
  'item': '物品'
};

/** 各类型抽取数量上限（时间实体稍宽，其余从严，避免标签刷屏） */
const TYPE_CAPS: Record<string, number> = {
  'datetime': 4,
  'location': 3,
  'person': 3,
  'org': 3,
  'course': 3,
  'money': 3,
  'phone': 3,
  'email': 3,
  'url': 3,
  'file': 3,
  'activity': 3,
  'item': 3
};

/** 取某类型的中文标签；未知类型回退到类型名本身 */
export function entityTypeLabel(type: string): string {
  const label: string | undefined = TYPE_LABELS[type];
  return label !== undefined && label.length > 0 ? label : type;
}

/** 把一条实体加入列表；type+text 去重，超出该类型上限则跳过 */
function pushUnique(list: EntityItem[], type: string, text: string): void {
  let t: string = text.trim();
  // 人物 @提及去掉 @ 符号；各类片段统一剥离开头虚字/介词
  if (type === 'person' && t.startsWith('@')) {
    t = t.substring(1);
  }
  t = trimLeadingParticles(t);
  if (t.length === 0) {
    return;
  }
  // 剥离虚字后仍命中停用词，或人物为代词/泛指，丢弃
  for (const stop of STOP_TEXTS) {
    if (t === stop) {
      return;
    }
  }
  if (type === 'person') {
    for (const pronoun of PERSON_PRONOUNS) {
      if (t === pronoun) {
        return;
      }
    }
  }
  for (const e of list) {
    if (e.type === type && e.text === t) {
      return;
    }
  }
  let count: number = 0;
  for (const e of list) {
    if (e.type === type) {
      count++;
    }
  }
  const cap: number = TYPE_CAPS[type] !== undefined ? TYPE_CAPS[type] : 3;
  if (count >= cap) {
    return;
  }
  list.push({ type: type, label: entityTypeLabel(type), text: t });
}

/** 按全局正则收集全部命中片段（正则须带 g 标志） */
function collectMatches(re: RegExp, text: string): string[] {
  const out: string[] = [];
  let m: RegExpExecArray | null = re.exec(text);
  while (m !== null) {
    out.push(m[0]);
    m = re.exec(text);
  }
  return out;
}

// ==================== 各类型正则（中文场景，R3 §5.2） ====================

/** 时间：相对日期 / 绝对日期 / 时分 / 截止表达 / N 天后 */
const RE_DATETIME: RegExp = /(?:今天|明天|后天|(?:本|下)?周[一二三四五六日天]|\d{1,2}月\d{1,2}日|截止(?:时间|日期)?|\d+天后)(?:凌晨|上午|早上|中午|下午|晚上)?(?:[一二三四五六七八九十\d]{1,3}点(?:半|\d{1,2}分)?)?|\d{1,2}:\d{2}/g;

/** 地点：教学楼号 / 场所词 / 校园简写（三教201）/ 线上会议平台 */
const RE_LOCATION: RegExp = /教学楼[A-Z]?\d{3}|[一二三四五六七八九十]教[A-Z]?\d{2,3}|[一-龥]{2,8}(?:会议室|教室|办公室|大厅|食堂|体育场|校区|实验室)|线上会议|腾讯会议|钉钉会议|视频会议|Zoom|地点(?:在)?[一-龥A-Za-z0-9]+(?:会议室|教室|办公室|楼)?/g;

/** 人物：@提及 + 称谓职务 */
const RE_PERSON: RegExp = /@[^\s@，。！？、：:]+|[一-龥]{1,2}(?:老师|经理|主任|部长|科长|组长|工|哥|姐)/g;

/** 机构：学校 / 公司 / 研究院 / 部门 / 社团 / 协会等 */
const RE_ORG: RegExp = /[一-龥]{2,}(?:大学|学院|公司|集团|研究院|研究中心|中心|部门|实验室|社团|协会)/g;

/** 课程：常见课名白名单 + 「XX课程」后缀 */
const RE_COURSE: RegExp = /高等数学|大学英语|数据结构|操作系统|计算机网络|组成原理|线性代数|概率论|大学物理|离散数学|马克思主义|毛泽东思想|[一-龥A-Za-z0-9]{2,}课程/g;

/** 金额：人民币符号 + 数字 + 元/块 */
const RE_MONEY: RegExp = /(?:￥|¥|人民币)?\d+(?:\.\d+)?\s*(?:元|块|块钱|￥|¥)/g;

/** 电话：手机号 + 常见座机 */
const RE_PHONE: RegExp = /1[3-9]\d{9}|0\d{2,3}-?\d{7,8}/g;

/** 邮箱 */
const RE_EMAIL: RegExp = /[\w.-]+@[\w.-]+\.\w+/g;

/** 链接：http(s) 与 www */
const RE_URL: RegExp = /https?:\/\/\S+|www\.\S+/g;

/** 文件：常见文档 / 表格 / 演示 / 压缩包 / 图片后缀 */
const RE_FILE: RegExp = /[一-龥A-Za-z0-9_.-]+\.(?:pdf|docx?|xlsx?|pptx?|zip|png|jpe?g)/g;

/** 活动 / 考试：关键词白名单（只取关键词本身，避免前缀虚字污染实体文本） */
const RE_ACTIVITY: RegExp = /考试|测验|期中|期末|答辩|汇报|比赛|报名|聚会|面试|体检|讲座|班会|运动会|彩排/g;

/** 物品：证件 / 电子设备 / 随身物品（关键词本身） */
const RE_ITEM: RegExp = /学生证|身份证|笔记本|充电器|充电宝|耳机|雨伞|证件|电脑|书|U盘|水杯/g;

/** 明显误报过滤：纯语气/停用词不作为实体文本 */
const STOP_TEXTS: string[] = ['中心', '部门', '社团', '协会', '课', '课程', '书'];

/** 人称代词 / 泛指称呼：@你/@我 类不是具体人物，不作为 person 实体 */
const PERSON_PRONOUNS: string[] = [
  '我', '你', '他', '她', '它', '我们', '你们', '他们', '咱们', '大家', '各位', '同学们'
];

/** 片段开头的虚字/介词/助词（正则前缀常把它们一并吃下，抽取后统一剥掉） */
const LEADING_PARTICLES: string[] = [
  '请', '把', '给', '在', '到', '对', '让', '向', '从', '将', '跟', '和', '与',
  '的', '了', '着', '过', '点', '时', '分', '去', '来', '于', '赴', '往', '回',
  '至', '系', '被', '由'
];

/** 反复剥离开头虚字/介词，直到首字为实体实词 */
function trimLeadingParticles(text: string): string {
  let t: string = text;
  let changed: boolean = true;
  while (changed) {
    changed = false;
    for (const p of LEADING_PARTICLES) {
      if (t.startsWith(p) && t.length > p.length) {
        t = t.substring(p.length);
        changed = true;
      }
    }
  }
  return t;
}

/** 过滤误报：长度过短或命中停用词的片段丢弃 */
function isAcceptable(text: string): boolean {
  const t: string = text.trim();
  if (t.length < 2) {
    return false;
  }
  for (const stop of STOP_TEXTS) {
    if (t === stop) {
      return false;
    }
  }
  return true;
}

/**
 * 从消息正文提取全部实体。
 * @param content 消息原文
 * @returns 按类型分组、出现顺序排序的实体列表；无实体时返回空数组
 */
export function extractEntities(content: string): EntityItem[] {
  const text: string = content === undefined || content === null ? '' : content;
  const list: EntityItem[] = [];
  if (text.length === 0) {
    return list;
  }

  for (const m of collectMatches(RE_DATETIME, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'datetime', m);
    }
  }
  for (const m of collectMatches(RE_LOCATION, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'location', m);
    }
  }
  for (const m of collectMatches(RE_PERSON, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'person', m);
    }
  }
  for (const m of collectMatches(RE_ORG, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'org', m);
    }
  }
  for (const m of collectMatches(RE_COURSE, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'course', m);
    }
  }
  for (const m of collectMatches(RE_MONEY, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'money', m);
    }
  }
  for (const m of collectMatches(RE_PHONE, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'phone', m);
    }
  }
  for (const m of collectMatches(RE_EMAIL, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'email', m);
    }
  }
  for (const m of collectMatches(RE_URL, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'url', m);
    }
  }
  for (const m of collectMatches(RE_FILE, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'file', m);
    }
  }
  for (const m of collectMatches(RE_ACTIVITY, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'activity', m);
    }
  }
  for (const m of collectMatches(RE_ITEM, text)) {
    if (isAcceptable(m)) {
      pushUnique(list, 'item', m);
    }
  }

  return list;
}

/** 实体序列化为 JSON 字符串（简单对象数组）；空列表返回 '[]' */
export function entitiesToJson(items: EntityItem[]): string {
  return JSON.stringify(items);
}

/**
 * 从 JSON 字符串解析实体列表。
 * try/catch 兜底：非法 JSON、非数组、字段非 string 一律返回 []，不抛错。
 */
export function parseEntities(json: string): EntityItem[] {
  if (json === undefined || json === null || json.trim().length === 0) {
    return [];
  }
  try {
    const parsed: Object = JSON.parse(json) as Object;
    if (!Array.isArray(parsed)) {
      return [];
    }
    const arr: Object[] = parsed as Object[];
    const out: EntityItem[] = [];
    for (const raw of arr) {
      const obj: Record<string, Object> = raw as Record<string, Object>;
      const typeVal: Object = obj['type'];
      const labelVal: Object = obj['label'];
      const textVal: Object = obj['text'];
      if (typeof typeVal !== 'string' || typeof labelVal !== 'string' || typeof textVal !== 'string') {
        continue;
      }
      out.push({ type: typeVal, label: labelVal, text: textVal });
    }
    return out;
  } catch (error) {
    return [];
  }
}
