"use client";

import { motion } from "framer-motion";
import { useEffect, useMemo, useState } from "react";
import { Mic, Sparkles } from "lucide-react";

const WORD_INTERVAL_MS = 80;
const HOLD_AFTER_COMPLETE_MS = 2000;
const FADE_DURATION_MS = 320;

const SCENARIOS = [
  {
    id: 1,
    speaker: "Interviewer",
    q: "Tell me about a challenging project you led.",
    ai: "I led a migration of our monolith to microservices, reduced deploy time by 60%, and improved uptime from 99.5% to 99.95%.",
  },
  {
    id: 2,
    speaker: "Engineering Manager",
    q: "What is your approach to code reviews?",
    ai: "I start with intent, then implementation. I ask whether the change solves the right problem before proposing style or structure adjustments.",
  },
  {
    id: 3,
    speaker: "Client",
    q: "How will we measure success after launch?",
    ai: "Define baseline conversion, retention, and activation metrics first. Then ship weekly experiments and compare directional lift against that baseline.",
  },
  {
    id: 4,
    speaker: "Panel",
    q: "How do you handle disagreements with senior stakeholders?",
    ai: "I align on goals, document tradeoffs clearly, and propose a measurable trial. Data usually resolves the disagreement faster than opinion.",
  },
];

export function AnimatedTranscription() {
  const [scenarioIndex, setScenarioIndex] = useState(0);
  const [visibleWordCount, setVisibleWordCount] = useState(0);
  const [isFading, setIsFading] = useState(false);

  const scenario = SCENARIOS[scenarioIndex];
  const aiWords = useMemo(() => scenario.ai.split(" "), [scenario.ai]);
  const visibleAIText = aiWords.slice(0, visibleWordCount).join(" ");

  useEffect(() => {
    if (isFading) {
      return;
    }

    if (visibleWordCount < aiWords.length) {
      const wordTimer = window.setTimeout(() => {
        setVisibleWordCount((prev) => Math.min(prev + 1, aiWords.length));
      }, WORD_INTERVAL_MS);
      return () => window.clearTimeout(wordTimer);
    }

    const holdTimer = window.setTimeout(() => {
      setIsFading(true);
    }, HOLD_AFTER_COMPLETE_MS);

    return () => window.clearTimeout(holdTimer);
  }, [aiWords.length, isFading, visibleWordCount]);

  useEffect(() => {
    if (!isFading) {
      return;
    }

    const fadeTimer = window.setTimeout(() => {
      setScenarioIndex((prev) => (prev + 1) % SCENARIOS.length);
      setVisibleWordCount(0);
      setIsFading(false);
    }, FADE_DURATION_MS);

    return () => window.clearTimeout(fadeTimer);
  }, [isFading]);

  return (
    <div className="relative w-full max-w-xl mx-auto">
      <div className="bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#1f1f1f] rounded-2xl p-6 shadow-[0_20px_60px_rgba(0,0,0,0.5)] h-[340px] flex flex-col">
        {/* Header */}
        <div className="flex items-center justify-between mb-6 flex-shrink-0">
          <div className="flex items-center gap-2">
            <motion.div
              animate={{ scale: [1, 1.2, 1] }}
              transition={{ duration: 2, repeat: Infinity }}
            >
              <Mic className="text-[#fed104]" size={18} />
            </motion.div>
            <span className="text-[#fed104] uppercase tracking-wider" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
              Live Transcript
            </span>
          </div>
          <div className="flex gap-1">
            {[0, 1, 2].map((i) => (
              <motion.div
                key={i}
                className="w-1 h-4 bg-[#fed104] rounded-full"
                animate={{ scaleY: [0.5, 1, 0.5] }}
                transition={{ duration: 1, repeat: Infinity, delay: i * 0.2 }}
              />
            ))}
          </div>
        </div>

        {/* Transcript lines */}
        <div className="space-y-3 flex-1 relative overflow-hidden">
          <motion.div
            key={scenario.id}
            animate={{ opacity: isFading ? 0 : 1, y: isFading ? -8 : 0 }}
            transition={{ duration: FADE_DURATION_MS / 1000 }}
            className="space-y-3"
          >
            <div className="flex flex-col gap-1 items-start">
              <span className="text-[#6b7280] uppercase tracking-wide" style={{ fontSize: 'var(--label-small)' }}>
                {scenario.speaker}
              </span>
              <div className="rounded-lg px-3 py-2 bg-[#161616] border border-[#252525]">
                <p className="text-[#d1d5db] text-sm">{scenario.q}</p>
              </div>
            </div>

            <div className="bg-[#fed104]/10 border border-[#fed104]/30 rounded-xl p-3 flex gap-2 items-start mt-2 min-h-[84px]">
              <Sparkles className="text-[#fed104] flex-shrink-0 mt-0.5" size={16} />
              <p className="text-[#fed104] text-sm leading-relaxed">
                {visibleAIText}
                {!isFading && visibleWordCount < aiWords.length && (
                  <motion.span
                    className="inline-block ml-1"
                    animate={{ opacity: [0.25, 1, 0.25] }}
                    transition={{ duration: 0.8, repeat: Infinity }}
                  >
                    ▊
                  </motion.span>
                )}
              </p>
            </div>
          </motion.div>
        </div>
      </div>
    </div>
  );
}
