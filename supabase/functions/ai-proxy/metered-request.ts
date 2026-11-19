import { MeteredCall } from "../_shared/metered-call.ts";
import { OutboundRequestTimeoutError } from "../_shared/outbound-fetch.ts";
import type { BudgetVerdict } from "./admission.ts";
import type { GenerationUsage } from "./openrouter-cost.ts";
import type { TokenCounts } from "./openrouter-stream.ts";
import { generateWhileScreening, screenAndReserve, settledValue } from "./screen-and-reserve.ts";
import { settlementFor } from "./usage-settlement.ts";

type Admission = {
  plan: { planId: string; creditsUsed: number; creditsLimit: number };
  budget: BudgetVerdict | null;
};

export interface MeteredEnvironment {
  call: (model: string) => MeteredCall;
  unavailable: () => Response;
  background: (work: Promise<void>) => void;
  lookupGeneration: (id: string) => Promise<GenerationUsage | undefined>;
  usageDeadlineMs: number;
  mark?: (name: string) => void;
  health?: (status: "ok" | "error", failure?: string) => void;
}

interface AdmissionRequest {
  model: string;
  admission: () => Promise<Admission | Response>;
  resolveModel: (model: string, admission: Admission) => string;
  /** Interactive streams only; background requests never take a speculative hold. */
  earlyCredits?: number;
}

export interface MeteredProviderResult {
  response: Response;
  usage: TokenCounts | Promise<TokenCounts>;
  providerAccepted?: boolean;
  servedModel?: string;
  /** Fixed-price STT can fall back to a model dearer than the original hold. */
  servedCredits?: number;
}

export interface MeteredOperation {
  credits: number;
  generate: (signal: AbortSignal) => Promise<MeteredProviderResult>;
  screening?: {
    mode: "before" | "parallelHold" | "overlap";
    check: () => Promise<Response | null>;
    discard?: (result: MeteredProviderResult) => Promise<void>;
  };
  fixedPrice?: boolean;
  durationSeconds?: number;
  estimatedInputTokens?: number;
  /** Warmup and document indexing finish their accounting before returning. */
  waitForSettlement?: boolean;
  providerFailure?: (response: Response) => Promise<Response>;
}

interface Preparation {
  screening?: Promise<Response | null>;
  mode?: string;
  hold: () => Promise<unknown | Response>;
}

/** Internal admission-time hold, retained or replaced when the plan picks a model. */
class AdmissionHold {
  private call?: MeteredCall;
  private pending?: Promise<unknown | Response>;

  constructor(private readonly request: AdmissionRequest, private readonly environment: MeteredEnvironment) {
    if (request.earlyCredits === undefined) return;
    this.call = environment.call(request.model);
    this.pending = this.call.hold(request.earlyCredits)
      .catch(() => environment.unavailable()).finally(() => environment.mark?.("reserved"));
  }

  async forModel(model: string): Promise<{ call: MeteredCall; pending?: Promise<unknown | Response> }> {
    if (model !== this.request.model && this.pending) {
      // A refused hold has nothing to return. A granted one is sized for the
      // model the client asked for; keeping it after a downgrade would inflate
      // the usage total and can fire an auto top-up charge that was not needed.
      await this.pending;
      await this.call?.refund(this.request.model);
      this.call = undefined;
      this.pending = undefined;
    }
    return { call: this.call ?? this.environment.call(model), pending: this.pending };
  }

  refund(): Promise<void> | undefined { return this.call?.refund(this.request.model); }
}

/**
 * One admitted paid request. Owns speculative admission/hold, screening, durable
 * dispatch, output release and the terminal ledger outcome. Transport and ledger
 * adapters vary; callers describe provider work without arranging these steps.
 */
export class MeteredRequest {
  private used = false;
  private servedModel: string;
  private readonly startedAt = Date.now();

  private constructor(
    readonly model: string,
    readonly admission: Admission,
    private readonly environment: MeteredEnvironment,
    private readonly call: MeteredCall,
    private readonly earlyHold?: Promise<unknown | Response>,
  ) {
    this.servedModel = model;
  }

  static async admit(request: AdmissionRequest, environment: MeteredEnvironment): Promise<MeteredRequest | Response> {
    const hold = new AdmissionHold(request, environment);
    try {
      const admission = await request.admission();
      environment.mark?.("admission");
      if (admission instanceof Response) {
        await hold.refund();
        return admission;
      }
      const model = request.resolveModel(request.model, admission);
      const held = await hold.forModel(model);
      return new MeteredRequest(model, admission, environment, held.call, held.pending);
    } catch (error) {
      await hold.refund();
      throw error;
    }
  }

  async execute(operation: MeteredOperation): Promise<MeteredProviderResult | Response> {
    if (this.used) throw new Error("Metered request already executed");
    this.used = true;
    try {
      const result = await this.perform(operation);
      if (result instanceof Response) return result;
      return await this.finish(result, operation);
    } catch (error) {
      await this.call.abandon(this.servedModel, this.duration(operation));
      throw error;
    }
  }

  private async perform(operation: MeteredOperation): Promise<MeteredProviderResult | Response> {
    const screening = this.beginScreening(operation.screening);
    const refusal = await this.prepare({ screening, mode: operation.screening?.mode,
      hold: () => this.earlyHold ?? this.call.hold(operation.credits) });
    if (refusal) return refusal;
    await this.call.dispatch();
    this.environment.mark?.("dispatch");
    return await this.generate(operation, screening);
  }

  private beginScreening(screen?: MeteredOperation["screening"]): Promise<Response | null> | undefined {
    const pending = screen?.check();
    // Observe an adapter rejection while a slow hold is still pending.
    pending?.catch(() => undefined);
    return pending;
  }

  private async generate(operation: MeteredOperation, screening?: Promise<Response | null>): Promise<MeteredProviderResult | Response> {
    const screen = operation.screening;
    if (screen?.mode === "overlap" && screening) return await this.generateScreened(operation, screen, screening);
    return await operation.generate(new AbortController().signal);
  }

  private async generateScreened(operation: MeteredOperation, screen: NonNullable<MeteredOperation["screening"]>,
    screening: Promise<Response | null>): Promise<MeteredProviderResult | Response> {
    const screened = await generateWhileScreening(screening, operation.generate, async pending => {
      const result = await pending;
      if (result.usage instanceof Promise) result.usage.catch(() => undefined);
      if (screen.discard) await screen.discard(result);
      else await result.response.body?.cancel("Input refused by moderation");
    });
    if (!("blocked" in screened)) return screened.result;
    await this.call.refund(this.model);
    return screened.blocked;
  }

  private async prepare(input: Preparation): Promise<Response | null> {
    if (input.mode === "before") return await this.prepareScreenFirst(input);
    if (input.mode === "parallelHold") {
      const result = await screenAndReserve(() => input.screening!, input.hold, () => this.call.refund(this.model));
      return result instanceof Response ? result : null;
    }
    return await this.prepareOverlapping(input);
  }

  private async prepareScreenFirst(input: Preparation): Promise<Response | null> {
    const refusal = await input.screening;
    if (refusal) {
      await this.call.refund(this.model);
      return refusal;
    }
    const result = await input.hold();
    return result instanceof Response ? result : null;
  }

  private async prepareOverlapping(input: Preparation): Promise<Response | null> {
    const reservation = await input.hold();
    this.environment.mark?.("reserve");
    const refusal = await this.knownRefusal(reservation, input.screening);
    if (refusal) {
      await this.call.refund(this.model);
      return refusal;
    }
    return reservation instanceof Response ? reservation : null;
  }

  private knownRefusal(reservation: unknown, screening?: Promise<Response | null>): Promise<Response | null | undefined> {
    if (!screening) return Promise.resolve(null);
    return reservation instanceof Response ? screening : settledValue(screening);
  }

  private async finish(result: MeteredProviderResult, operation: MeteredOperation): Promise<MeteredProviderResult | Response> {
    this.servedModel = result.servedModel ?? this.model;
    if (result.servedCredits !== undefined) this.call.resize(result.servedCredits);
    if (!result.response.ok && !result.providerAccepted) {
      await this.call.refund(this.servedModel, this.duration(operation));
      return operation.providerFailure ? await operation.providerFailure(result.response) : result;
    }
    this.environment.health?.("ok");
    const settlement = this.settle(result, operation, this.duration(operation));
    if (operation.waitForSettlement) await settlement;
    else this.environment.background(settlement.catch(error => console.error("Usage log error:", error)));
    return result;
  }

  private async settle(result: MeteredProviderResult, operation: MeteredOperation, durationSeconds: number): Promise<void> {
    try { await this.recordSettlement(result, operation, durationSeconds); }
    catch (error) {
      // A failed billed-usage lookup must not leave a dispatched request without
      // a terminal checkpoint. The existing reconciler still owns lost writes.
      await this.call.markUnknown(this.servedModel, durationSeconds);
      this.environment.health?.("error", "PROVIDER_USAGE_UNAVAILABLE");
      console.error("Usage settlement unavailable:", error);
    }
  }

  private async recordSettlement(result: MeteredProviderResult, operation: MeteredOperation, durationSeconds: number): Promise<void> {
    const settlement = await settlementFor(this.usage(result.usage), {
      // The model that answered sets the rate. A fallback or primary swap inside the
      // provider call (decisions try mammoth before jev) must not be priced as the
      // model the client asked for.
      pricedModel: this.servedModel, fixedPrice: operation.fixedPrice === true,
      heldCredits: this.call.heldCredits, estimatedInputTokens: operation.estimatedInputTokens ?? 0,
      lookupGeneration: this.environment.lookupGeneration,
    });
    if (settlement.outcome === "settled") {
      const { credits, tokensIn, tokensOut } = settlement;
      await this.call.settle({ model: this.servedModel, credits, tokensIn, tokensOut, durationSeconds });
    } else await this.call.markUnknown(this.servedModel, durationSeconds);
    if (settlement.healthFailure) this.environment.health?.("error", settlement.healthFailure);
  }

  private async usage(usage: TokenCounts | Promise<TokenCounts>): Promise<TokenCounts> {
    if (!(usage instanceof Promise)) return usage;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const timeout = new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(new OutboundRequestTimeoutError(this.environment.usageDeadlineMs)), this.environment.usageDeadlineMs);
    });
    try { return await Promise.race([usage, timeout]); }
    finally { clearTimeout(timer); }
  }

  private duration(operation: MeteredOperation): number {
    return operation.durationSeconds ?? (Date.now() - this.startedAt) / 1000;
  }
}
