const MESSAGES = {
  busy: 'This session is already running',
  staleRun: 'This run has ended or belongs to another session',
  invalidMessage: 'Agent message has an invalid format or order',
  identityConflict: 'The same agent message or tool call has conflicting content',
  needsRecovery: 'The previous tool call has not finished; retry to recover first',
  cannotResume: 'This run is complete or has later messages, so it cannot continue',
} as const;

export type StoreErrorCode = keyof typeof MESSAGES;

export class StoreError extends Error {
  readonly code: StoreErrorCode;

  constructor(code: StoreErrorCode) {
    super(MESSAGES[code]);
    this.code = code;
  }
}
