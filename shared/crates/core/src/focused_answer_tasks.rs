//! Task semantics are shared; platform chips provide only presentation.
pub(crate) fn instruction(task: &str) -> &'static str {
    match task {
        "shorter" => "Make the previous response shorter using fewer words. Preserve its purpose: if it is a question, return one shorter question; otherwise use at most two short speakable sentences. Remove filler. Do not invent facts, metrics, tools, or experience.",
        "giveexample" => "Add one concise, concrete example using only evidence in the profile or human meeting context. If no supported example exists, keep it general and transparent. Do not invent facts, metrics, tools, or experience.",
        "moretechnical" => "Make the previous response more technically precise by explaining the supported mechanism, implementation choice, or trade-off. Do not invent technologies, architecture, metrics, or experience.",
        "strongerresult" => "Strengthen the outcome and business impact in the previous response. Lead with the result and use only supported evidence or metrics. Do not invent results, numbers, or experience.",
        "clarify" => "Return one short question the user can ask the speaker before answering, or say none is needed. Imagine answering the original question for this speaker right now, using only the original question, the recent conversation and the user's profile. Notice what you would have to guess: a fact the answer turns on, or something the question refers to that the recent conversation never established. If a wrong guess would make the answer miss, ask for that single most important fact in the speaker's own words, in the effective answer language. If nothing important would have to be guessed, return exactly: No question needed. Do not answer the original question and do not invent context, facts, or assumptions.",
        "discovery" => "Return exactly one useful discovery question to understand the other person's needs. Use the recent conversation; do not repeat an already answered question.",
        "handleobjection" => "Acknowledge the most recent concern and suggest a concise response using only supplied facts. Never offer an unapproved discount, deadline, scope or guarantee. Ask a clarification if needed.",
        "nextstep" => "Suggest one next step based on the recent conversation. Label it as a suggestion, never as an agreed commitment. Do not invent an owner or deadline.",
        "recap" => "Summarize only the supplied recent human conversation in at most three short bullets. Distinguish agreements from suggestions. Do not treat an AI answer as something a participant said.",
        "decision" => "Identify the latest explicitly agreed decision in the supplied human conversation. Use exactly two lines: Decision: <decision> and Evidence: <verbatim transcript quote in double quotes>. If no decision was agreed, return only No decision captured. Never turn a proposal into a decision.",
        "action" => "Identify an explicitly committed action in the supplied human conversation. Use four labeled lines: Action: <action>, Owner: <explicit owner or Not assigned>, Due: <explicit deadline or Not specified>, Evidence: <verbatim transcript quote in double quotes>. Copy Owner and Due values verbatim from the evidence, without translation. If absent, return only No action captured.",
        "note" => "Follow the user's private note about the answer. If it asks a new question, answer that question instead; otherwise rewrite the previous response. Use only supplied facts. Never expose private constraints.",
        _ => "",
    }
}
