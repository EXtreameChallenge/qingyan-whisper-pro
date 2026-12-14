/**
 * R24：AI 助理聊天记录（持久化用）。
 *
 * 与 ChatPage 内的 ChatMsg 刻意分开：
 *   ChatMsg 是**视图模型**（含 source/retrieved/acted 等瞬时状态、id 为页内序号）；
 *   ChatRecord 是**存储模型**（id 为数据库自增主键、只有落库必需的字段）。
 * 两者混用会导致「恢复历史后 msgId 与 DB id 撞车」。
 */
@ObservedV2
export class ChatRecord {
  @Trace id: number = 0;
  @Trace sessionId: string = 'default';
  /** user | assistant */
  @Trace role: string = 'user';
  @Trace content: string = '';
  @Trace timestamp: number = 0;
}
