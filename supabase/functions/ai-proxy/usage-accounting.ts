// The database owns the state machine. Every operation can be retried with the
// same server-generated request ID without charging or settling twice.
export interface UsageResult {
  outcome: "settled" | "refunded" | "unknown";
  model: string;
  credits: number;
  tokensIn: number;
  tokensOut: number;
  durationSeconds: number;
}

export class UsageAccounting {
  readonly requestId = crypto.randomUUID();

  constructor(
    // Supabase client and the credential-free test double share this boundary.
    // deno-lint-ignore no-explicit-any
    private readonly db: any,
    readonly userId: string,
    readonly requestType: string,
    readonly model: string,
  ) {}

  reserve(credits: number) {
    return this.db.rpc("reserve_ai_usage", {
      p_request_id: this.requestId, p_user_id: this.userId,
      p_request_type: this.requestType, p_model: this.model,
      p_credits: credits,
    });
  }

  async dispatch(): Promise<void> {
    const { data, error } = await this.db.rpc("dispatch_ai_usage", {
      p_request_id: this.requestId, p_user_id: this.userId,
    });
    // A lost acknowledgement must never dispatch untracked provider work.
    if (error || data !== true) throw new Error("Usage dispatch checkpoint unavailable");
  }

  async complete(result: UsageResult): Promise<void> {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const { data, error } = await this.db.rpc("complete_ai_usage", {
          p_request_id: this.requestId, p_user_id: this.userId,
          p_outcome: result.outcome, p_model: result.model,
          p_credits: result.credits, p_tokens_in: result.tokensIn,
          p_tokens_out: result.tokensOut, p_duration_seconds: result.durationSeconds,
        });
        if (!error && data) {
          // A durable ready row survives even when immediate settlement fails.
          if (data.pending) console.error("Usage queued for reconciliation", this.requestId);
          return;
        }
      } catch { /* Retry an ambiguous transport failure with the same key. */ }
    }
    // The stale-reservation reconciler still owns the hold if both writes fail.
    console.error("Usage result checkpoint failed", this.requestId);
  }
}
