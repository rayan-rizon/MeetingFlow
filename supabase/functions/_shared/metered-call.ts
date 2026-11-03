import type { JsonResponder } from "./http.ts";

/**
 * The credit lifecycle of metered provider work, in one place.
 *
 * A `MeteredCall` is one request: a hold, an optional dispatch checkpoint, then
 * exactly one outcome. A `MeteredLease` is one streaming lane: a lease, then one
 * finalization. The database owns the state machines and every write can be
 * retried with the same id without charging twice; these own when each write
 * happens and what a failure means.
 *
 * The rules:
 * - Nothing reaches a provider before `dispatch` succeeds. A lost acknowledgement
 *   must never dispatch untracked provider work.
 * - Provider work that delivered nothing is refunded.
 * - A failure after dispatch is `unknown`: the provider may have charged us, so
 *   the hold is kept. A failure before dispatch is refunded.
 * - A call has one outcome. Anything after the first is ignored.
 */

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

export interface UsageReservation {
  creditsUsed: number;
  creditsLimit: number;
  planId: string;
}

/**
 * Stable machine-readable marker for "the allowance and any credit packs are
 * spent". Clients key the out-of-credits paywall (top up / upgrade / wait for
 * the reset) on this rather than on the prose `error`, which is for people.
 */
export const CREDITS_EXHAUSTED = "credits_exhausted";

type Phase = "idle" | "held" | "dispatched" | "closed";

export class MeteredCall {
  private phase: Phase = "idle";
  private pendingHold: Promise<unknown> | null = null;
  private credits = 0;

  constructor(
    private readonly accounting: UsageAccounting,
    private readonly json: JsonResponder,
  ) {}

  /** What an `unknown` outcome keeps, and the ceiling of a partial charge. */
  get heldCredits(): number {
    return this.credits;
  }

  /** A hold is in place and no outcome is recorded yet. */
  get isOpen(): boolean {
    return this.phase === "held" || this.phase === "dispatched";
  }

  /**
   * Places the hold, or returns the refusal to send. Safe to start beside other
   * work: `refund` waits for a hold still in flight.
   */
  hold(credits: number): Promise<UsageReservation | Response> {
    this.credits = credits;
    const result = this.placeHold(credits);
    this.pendingHold = result;
    return result;
  }

  /** The served model costs more than the hold was sized for. */
  resize(credits: number): void {
    this.credits = credits;
  }

  /** The checkpoint before paid work. Throws if it cannot be made durable. */
  async dispatch(): Promise<void> {
    await this.accounting.dispatch();
    this.phase = "dispatched";
  }

  async refund(model: string, durationSeconds = 0): Promise<void> {
    await this.pendingHold?.catch(() => undefined);
    if (!this.isOpen) return;
    await this.close({ outcome: "refunded", model, credits: 0, tokensIn: 0, tokensOut: 0, durationSeconds });
  }

  async settle(result: Omit<UsageResult, "outcome">): Promise<void> {
    if (this.isOpen) await this.close({ ...result, outcome: "settled" });
  }

  async markUnknown(model: string, durationSeconds: number): Promise<void> {
    if (!this.isOpen) return;
    await this.close({ outcome: "unknown", model, credits: this.credits, tokensIn: 0, tokensOut: 0, durationSeconds });
  }

  /** The request failed. Refunds a hold never dispatched; keeps one that was. */
  async abandon(model: string, durationSeconds: number): Promise<void> {
    if (this.phase === "dispatched") await this.markUnknown(model, durationSeconds);
    else await this.refund(model);
  }

  private close(result: UsageResult): Promise<void> {
    this.phase = "closed";
    return this.accounting.complete(result);
  }

  private async placeHold(credits: number): Promise<UsageReservation | Response> {
    const { data, error } = await this.accounting.reserve(credits);

    if (error) {
      if (error.code === "P0005") {
        return this.json({ error: "Monthly screen capture limit reached. Upgrade to keep capturing, or wait for the next billing period.",
          code: "capture_limit", upgrade_required: true }, 403);
      }
      // P0002 is the reservation function's explicit "email not verified" signal.
      // It has to stay distinguishable from "out of credits": one is fixed by
      // clicking a link, the other by upgrading, and telling a user the wrong one
      // sends them to the wrong place.
      if (error.code === "P0002" || /not verified/i.test(error.message ?? "")) {
        return this.json({
          error: "Confirm your email address to start using AI features.",
          verification_required: true,
        }, 403);
      }
      console.error("reserve_ai_usage RPC error:", error.message, error.code);
      return this.json({ error: "Usage accounting unavailable" }, 503);
    }

    const row = data?.[0];
    if (!row?.allowed) {
      // Every 429 this function can emit says "Usage limit exceeded" or nothing
      // useful, which made a refused request impossible to attribute from the
      // outside: three different gates, one indistinguishable response.
      console.warn(
        `REFUSED reserve_ai_usage user=${this.accounting.userId} cost=${credits} ` +
        `used=${row?.credits_used ?? "?"} limit=${row?.credit_limit ?? "?"} plan=${row?.plan_id ?? "?"}`,
      );
      return this.json({
        error: "Usage limit exceeded",
        code: CREDITS_EXHAUSTED,
        credits_used: row?.credits_used ?? 0,
        credits_limit: row?.credit_limit ?? 0,
        plan_id: row?.plan_id ?? "free",
        upgrade_required: true,
      }, 429);
    }

    this.phase = "held";
    return { creditsUsed: row.credits_used, creditsLimit: row.credit_limit, planId: row.plan_id };
  }
}

export interface LeaseRequest {
  userId: string;
  model: string;
  lane: string;
  /**
   * Set (even to "") to run the Free-tier eligibility check and the lease in
   * one database call. A refusal then comes back as `free_refused`, before any
   * lease exists.
   */
  deviceId?: string;
}

export type LeaseStart =
  | { kind: "granted"; lease: MeteredLease }
  | { kind: "error"; error: { code?: string; message?: string } }
  | { kind: "free_refused"; reason: string }
  // deno-lint-ignore no-explicit-any
  | { kind: "refused"; row: any };

const FINALIZE_RETRY_DELAYS_MS = [0, 1_000, 3_000];

/** One lane's credit lease. Finalizing settles the seconds actually streamed. */
export class MeteredLease {
  private finalization: Promise<void> | null = null;

  private constructor(
    // deno-lint-ignore no-explicit-any
    private readonly db: any,
    private readonly userId: string,
    private readonly leaseId: string,
    private readonly label: string,
    private readonly sleep: (ms: number) => Promise<void>,
  ) {}

  static async start(
    // deno-lint-ignore no-explicit-any
    db: any,
    request: LeaseRequest,
    label: string,
    sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms)),
  ): Promise<LeaseStart> {
    const combined = request.deviceId !== undefined;
    const { data, error } = combined
      ? await db.rpc("start_admitted_stream_usage_lease", {
        p_user_id: request.userId,
        p_device_id: request.deviceId!.slice(0, 200),
        p_model: request.model,
        p_lane_count: 1,
        p_lane: request.lane,
      })
      : await db.rpc("start_deepgram_stream_usage_lease", {
        p_user_id: request.userId,
        p_model: request.model,
        p_lane_count: 1,
        p_lane: request.lane,
      });
    if (error) return { kind: "error", error };
    const row = data?.[0];
    if (combined && typeof row?.refusal === "string" && row.refusal) {
      return { kind: "free_refused", reason: row.refusal };
    }
    if (!row?.allowed || !row?.lease_id) return { kind: "refused", row };
    return { kind: "granted", lease: new MeteredLease(db, request.userId, row.lease_id, label, sleep) };
  }

  /**
   * Safe to call from every way a relay can end: the first call does the work
   * and the rest share it.
   *
   * A single failed finalize (a statement timeout while the database was slow,
   * seen 2026-09-27) left the lease active until it expired; the next connection
   * then billed the whole 120s reservation instead of the seconds actually
   * streamed. Finalize is idempotent — it returns early once the lease is no
   * longer active — so retrying is safe.
   */
  finalize(audioSeconds: () => number): Promise<void> {
    this.finalization ??= this.finalizeWithRetries(audioSeconds);
    return this.finalization;
  }

  private async finalizeWithRetries(audioSeconds: () => number): Promise<void> {
    for (const delayMs of FINALIZE_RETRY_DELAYS_MS) {
      if (delayMs > 0) await this.sleep(delayMs);
      const { error } = await this.db.rpc("finalize_deepgram_stream_usage_lease", {
        p_user_id: this.userId,
        p_lease_id: this.leaseId,
        p_audio_seconds: audioSeconds(),
      });
      if (!error) return;
      console.error(
        `Stream lease finalization failed (${this.label}, attempt after ${delayMs}ms):`,
        error.message,
      );
    }
  }
}
