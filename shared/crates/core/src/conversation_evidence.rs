//! Bounded human evidence, independent of transcript bubble pruning. No network,
//! phrase matching or model calls. The same snapshots are used by both clients.
use crate::models::{ConversationTurn, SpeakerLabel, UtteranceIntent};
use sha2::{Digest, Sha256};

#[derive(Debug, Clone, uniffi::Record)]
pub struct ConversationSnapshot {
    pub request_id: String,
    pub fingerprint: String,
    pub context_key: String,
    pub evidence_ids: Vec<String>,
    pub pending_request_id: Option<String>,
    pub turns: Vec<ConversationTurn>,
    pub incomplete: bool,
}

#[derive(Default)]
pub(crate) struct ConversationEvidence {
    turns: Vec<ConversationTurn>,
    generation: u64,
    dropped_through: Option<i64>,
    answered_through: Option<i64>,
}

impl ConversationEvidence {
    const MAX_TURNS: usize = 512;
    const MAX_BYTES: usize = 256_000;

    pub fn observe(&mut self, turn: &ConversationTurn) {
        if turn.speaker == SpeakerLabel::Ai || turn.text.trim().is_empty() {
            return;
        }
        if let Some(existing) = self.turns.iter_mut().find(|t| t.id == turn.id) {
            *existing = turn.clone();
        } else {
            self.turns.push(turn.clone());
        }
        self.turns.sort_by_key(|t| t.timestamp_ms);
        self.trim();
    }

    fn trim(&mut self) {
        let mut bytes: usize = self.turns.iter().map(|t| t.text.len()).sum();
        while self.turns.len() > Self::MAX_TURNS || bytes > Self::MAX_BYTES {
            let dropped = self.turns.remove(0);
            bytes -= dropped.text.len();
            self.dropped_through = Some(dropped.timestamp_ms);
        }
    }

    pub fn clear(&mut self) {
        self.turns.clear();
        self.dropped_through = None;
        self.answered_through = None;
        self.generation = self.generation.wrapping_add(1);
    }

    pub fn complete(&mut self, turn: &ConversationTurn) {
        self.answered_through = Some(
            self.answered_through
                .unwrap_or(i64::MIN)
                .max(turn.timestamp_ms),
        );
    }

    pub fn remove(&mut self, id: &str) {
        self.turns.retain(|turn| turn.id != id);
    }

    pub fn context_key(&self, excluding_id: &str) -> String {
        let mut hash = Sha256::new();
        hash.update(self.generation.to_le_bytes());
        for turn in self.turns.iter().filter(|t| t.id != excluding_id) {
            hash_turn(&mut hash, turn);
        }
        format!("{:x}", hash.finalize())
    }

    pub fn snapshot(&self, request: &ConversationTurn, budget: u32) -> ConversationSnapshot {
        let eligible: Vec<_> = self.turns.iter().filter(|t| t.id != request.id).collect();
        let evidence_ids: Vec<_> = eligible.iter().map(|turn| turn.id.clone()).collect();
        let mut context_hash = Sha256::new();
        for turn in &eligible {
            context_hash
                .update(serde_json::to_vec(&(turn.speaker, &turn.text)).unwrap_or_default());
        }
        let (selected, incomplete, pending_request_id) =
            self.select_evidence(request, eligible, budget);
        ConversationSnapshot {
            request_id: request.id.clone(),
            fingerprint: self.fingerprint(request, &evidence_ids),
            context_key: format!("{:x}", context_hash.finalize()),
            evidence_ids,
            pending_request_id,
            turns: selected,
            incomplete,
        }
    }

    fn select_evidence(
        &self,
        request: &ConversationTurn,
        eligible: Vec<&ConversationTurn>,
        budget: u32,
    ) -> (Vec<ConversationTurn>, bool, Option<String>) {
        let mut remaining = budget as usize;
        let mut selected = Vec::new();
        let pending = self
            .pending_request(request)
            .filter(|turn| turn.estimated_tokens() + 8 <= remaining);
        let pending_id = pending.map(|turn| turn.id.clone());
        if let Some(turn) = pending {
            remaining -= turn.estimated_tokens() + 8;
            selected.push(turn.clone());
        }
        let mut incomplete = self
            .dropped_through
            .is_some_and(|time| self.unresolved(time));
        // Newest evidence first within the request, then retain spoken order.
        // Omitted unresolved material is explicit, never silently summarized.
        for turn in eligible.into_iter().rev() {
            if Some(&turn.id) == pending_id.as_ref() {
                continue;
            }
            let tokens = turn.estimated_tokens() + 8;
            if tokens > remaining {
                incomplete |= self.unresolved(turn.timestamp_ms);
                continue;
            }
            remaining -= tokens;
            selected.push(turn.clone());
        }
        let order: std::collections::HashMap<_, _> = self
            .turns
            .iter()
            .enumerate()
            .map(|(index, turn)| (turn.id.as_str(), index))
            .collect();
        selected.sort_by_key(|turn| order.get(turn.id.as_str()).copied().unwrap_or(usize::MAX));
        (selected, incomplete, pending_id)
    }

    fn unresolved(&self, time: i64) -> bool {
        self.answered_through.is_none_or(|answered| time > answered)
    }

    fn pending_request(&self, current: &ConversationTurn) -> Option<&ConversationTurn> {
        let captured = self
            .turns
            .iter()
            .find(|turn| turn.id == current.id)
            .unwrap_or(current);
        if is_request(captured) {
            return None;
        }
        self.turns.iter().rev().find(|turn| {
            if turn.timestamp_ms >= current.timestamp_ms {
                return false;
            }
            if !self.unresolved(turn.timestamp_ms) {
                return false;
            }
            is_request(turn)
        })
    }

    pub fn is_current(&self, request: &ConversationTurn, snapshot: &ConversationSnapshot) -> bool {
        snapshot.request_id == request.id
            && snapshot.fingerprint == self.fingerprint(request, &snapshot.evidence_ids)
    }

    fn fingerprint(&self, request: &ConversationTurn, evidence_ids: &[String]) -> String {
        let mut hash = Sha256::new();
        hash.update(self.generation.to_le_bytes());
        hash_turn(&mut hash, request);
        // Candidate speech after the question is their answer, not a reason to
        // clear the copilot. Later interviewer evidence invalidates the draft.
        for turn in self
            .turns
            .iter()
            .filter(|t| affects_answer(t, request, evidence_ids))
        {
            hash_turn(&mut hash, turn);
        }
        format!("{:x}", hash.finalize())
    }
}

fn is_request(turn: &ConversationTurn) -> bool {
    if turn.speaker != SpeakerLabel::Interviewer {
        return false;
    }
    matches!(
        turn.utterance_intent,
        UtteranceIntent::Question | UtteranceIntent::Instruction
    )
}

fn affects_answer(
    turn: &ConversationTurn,
    request: &ConversationTurn,
    evidence_ids: &[String],
) -> bool {
    if turn.id == request.id {
        return true;
    }
    if turn.timestamp_ms <= request.timestamp_ms {
        return true;
    }
    if evidence_ids.contains(&turn.id) {
        return true;
    }
    turn.speaker == SpeakerLabel::Interviewer
}

fn hash_turn(hash: &mut Sha256, turn: &ConversationTurn) {
    // Recognition confidence/category updates do not change what was said.
    hash.update(
        serde_json::to_vec(&(
            &turn.id,
            turn.speaker,
            &turn.text,
            turn.timestamp_ms,
            &turn.detected_language,
        ))
        .unwrap_or_default(),
    );
}
