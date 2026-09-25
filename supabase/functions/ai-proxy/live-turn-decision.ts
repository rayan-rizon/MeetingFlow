export const JEV_DECISION_MODEL = "typesafe/jev-1.13";

export type LiveTurnDecisionPayload = {
  text: string;
  phase: "partial" | "final";
  local_intent: string;
  local_category: string;
};

const ALLOWED_INTENTS = new Set([
  "question", "checkIn", "acknowledgement", "instruction",
  "scheduling", "statement", "filler", "unknown",
]);
const ALLOWED_CATEGORIES = new Set([
  "behavioral", "technical", "situational", "competency", "roleplay",
  "small_talk", "case_study", "system_design", "culture_fit", "unknown",
]);
const ROUTES = new Set(["wait", "ignore", "brief", "answer"]);

export function validateLiveTurnDecisionPayload(value: unknown): string | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return "Invalid decision payload";
  const body = value as Record<string, unknown>;
  if (typeof body.text !== "string" || body.text.trim().length === 0) return "Transcript text is required";
  if (body.text.length > 4_000) return "Transcript text is too long";
  if (body.phase !== "partial" && body.phase !== "final") return "Invalid transcript phase";
  if (typeof body.local_intent !== "string" || !ALLOWED_INTENTS.has(body.local_intent)) return "Invalid local intent";
  if (typeof body.local_category !== "string" || !ALLOWED_CATEGORIES.has(body.local_category)) return "Invalid local category";
  return null;
}

export function buildJevDecisionRequest(body: LiveTurnDecisionPayload): Record<string, unknown> {
  // Keep this to the alpha Decisions schema. Unlike chat completions, this
  // endpoint rejects provider-routing fields such as zdr/data_collection.
  return {
    model: JEV_DECISION_MODEL,
    state: {
      transcript: body.text.trim(),
      phase: body.phase,
      local_intent: body.local_intent,
      local_category: body.local_category,
    },
    questions: {
      route: {
        type: "choice",
        instructions: "Choose what a real-time meeting copilot should do for this speaker turn.",
        criteria: {
          wait: "The transcript is an incomplete mid-speech fragment or the speaker is likely still forming the request. Do not answer yet.",
          ignore: "Background or context the speaker is giving, thinking aloud, filler, or an acknowledgement — speech after which the listener is not expected to respond.",
          brief: "This is a completed check-in, scheduling item, instruction, greeting, or small conversational turn needing only a short reply.",
          answer: "The listener is now expected to respond substantively, even without a question mark: a question or request; pushback, criticism or disagreement with what the listener said (including remarks on the listener's previous answer); a stated concern about the listener or their proposal; a request for more detail, specifics or an example; a new topic opened for the listener (\"let's talk about...\"); a hypothetical scenario set up for them; or a hand-over such as \"that's all my questions\".",
        },
      },
      category: {
        type: "choice",
        instructions: "Classify the meeting turn for response guidance. Use unknown when no specialized category fits.",
        criteria: {
          behavioral: "Past experience or a concrete example from the speaker's history.",
          technical: "Technical knowledge, implementation, debugging, or engineering concepts.",
          situational: "A hypothetical situation and how the person would respond.",
          competency: "Strengths, weaknesses, motivation, pressure, goals, or job fit.",
          roleplay: "An explicit role-play request.",
          small_talk: "Greeting, closing, thanks, or light conversation.",
          case_study: "A business case, estimation exercise, or structured scenario analysis.",
          system_design: "Architecture, scalability, or system design.",
          culture_fit: "Collaboration, values, leadership, workplace, or team culture.",
          unknown: "No specialized category fits.",
        },
      },
    },
  };
}

type ChoiceAnswer = {
  type?: unknown;
  choice?: unknown;
  confidence?: unknown;
  probabilities?: unknown;
};

function selectedConfidence(answer: ChoiceAnswer, selected: string): number | null {
  if (typeof answer.confidence === "number" && Number.isFinite(answer.confidence)) {
    return answer.confidence;
  }
  if (answer.probabilities && typeof answer.probabilities === "object") {
    const probability = (answer.probabilities as Record<string, unknown>)[selected];
    if (typeof probability === "number" && Number.isFinite(probability)) return probability;
  }
  return null;
}

export function normalizeJevDecisionResponse(value: unknown): {
  body: Record<string, unknown>;
  tokensIn: number;
  tokensOut: number;
} {
  if (!value || typeof value !== "object") throw new Error("Malformed Jev response");
  const raw = value as Record<string, unknown>;
  const answers = raw.answers as Record<string, ChoiceAnswer> | undefined;
  const routeAnswer = answers?.route;
  const categoryAnswer = answers?.category;
  const route = typeof routeAnswer?.choice === "string" ? routeAnswer.choice : "";
  const category = typeof categoryAnswer?.choice === "string" ? categoryAnswer.choice : "";
  const confidence = routeAnswer ? selectedConfidence(routeAnswer, route) : null;
  const categoryConfidence = categoryAnswer ? selectedConfidence(categoryAnswer, category) : null;
  if (routeAnswer?.type !== "choice" || !ROUTES.has(route) || confidence === null || confidence < 0 || confidence > 1) {
    throw new Error("Malformed Jev route answer");
  }
  if (categoryAnswer?.type !== "choice" || !ALLOWED_CATEGORIES.has(category)) {
    throw new Error("Malformed Jev category answer");
  }
  const usage = raw.usage && typeof raw.usage === "object"
    ? raw.usage as Record<string, unknown>
    : {};
  const input = usage.input_tokens ?? usage.inputTokens;
  const output = usage.output_tokens ?? usage.outputTokens;
  return {
    body: {
      route,
      confidence,
      category,
      category_confidence: categoryConfidence,
      model: typeof raw.model === "string" ? raw.model : JEV_DECISION_MODEL,
    },
    tokensIn: typeof input === "number" && Number.isFinite(input) ? Math.max(0, Math.round(input)) : 0,
    tokensOut: typeof output === "number" && Number.isFinite(output) ? Math.max(0, Math.round(output)) : 0,
  };
}
