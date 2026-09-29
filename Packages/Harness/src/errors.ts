const MESSAGES = {
  busy: '这个会话正在运行',
  staleRun: '这次运行已经结束或不属于当前会话',
  invalidMessage: 'Agent 消息格式或顺序无效',
  identityConflict: '同一条 Agent 消息或工具调用的内容发生冲突',
  needsRecovery: '上一轮工具调用尚未完成，请先重试恢复',
  cannotResume: '这次运行已完成，或已有后续对话，不能继续',
} as const;

export type StoreErrorCode = keyof typeof MESSAGES;

export class StoreError extends Error {
  readonly code: StoreErrorCode;

  constructor(code: StoreErrorCode) {
    super(MESSAGES[code]);
    this.code = code;
  }
}
