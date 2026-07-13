"use client";

import { motion } from "framer-motion";
import { useEffect, useMemo, useState } from "react";
import { AlignLeft, ArrowRight, Lightbulb, Sparkles, User } from "lucide-react";

const BRAND = "#f6a50d";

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

function ActionChip({ icon: Icon, label }: { icon: typeof AlignLeft; label: string }) {
  return (
    <span className="flex items-center gap-1.5 rounded-full border border-white/10 bg-white/[0.04] px-3 py-1.5 text-[11px] font-semibold text-[#cbd5e1] transition-colors hover:border-white/20 hover:text-white">
      <Icon size={11} />
      {label}
    </span>
  );
}

export function AnimatedTranscription() {
  const [scenarioIndex, setScenarioIndex] = useState(0);
  const [visibleWordCount, setVisibleWordCount] = useState(0);
  const [isFading, setIsFading] = useState(false);

  const scenario = SCENARIOS[scenarioIndex];
  const aiWords = useMemo(() => scenario.ai.split(" "), [scenario.ai]);
  const visibleAIText = aiWords.slice(0, visibleWordCount).join(" ");
  const aiComplete = visibleWordCount >= aiWords.length;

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
      <div
        className="rounded-2xl border border-white/[0.07] p-5 shadow-[0_20px_60px_rgba(0,0,0,0.5)] h-[380px] flex flex-col"
        style={{ background: "rgba(12,12,13,0.92)", backdropFilter: "blur(24px)" }}
      >
        {/* Header — matches the app's overlay header */}
        <div className="flex items-center justify-between mb-5 flex-shrink-0">
          <div className="flex items-center gap-2.5">
            <span className="relative flex h-2.5 w-2.5">
              <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-emerald-400 opacity-60" />
              <span className="relative inline-flex h-2.5 w-2.5 rounded-full bg-emerald-400 shadow-[0_0_10px_rgba(52,211,153,0.9)]" />
            </span>
            <span className="text-sm font-semibold text-white">Listening to meeting</span>
          </div>
          <div className="flex gap-1">
            {[0, 1, 2].map((i) => (
              <motion.div
                key={i}
                className="w-1 h-4 rounded-full"
                style={{ background: BRAND }}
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
            {/* Speaker bubble — same style as the app transcript */}
            <div className="flex flex-col gap-1.5 items-start">
              <span className="flex items-center gap-1.5 pl-1 text-[10px] font-bold uppercase tracking-[0.14em] text-[#60a5fa]">
                <span className="flex h-4 w-4 items-center justify-center rounded-full bg-[#3b82f6]/25">
                  <User size={9} className="text-[#93c5fd]" />
                </span>
                {scenario.speaker}
              </span>
              <div
                className="rounded-2xl px-4 py-2.5"
                style={{
                  background: "linear-gradient(160deg, #131a28, #0e1420)",
                  border: "1px solid rgba(96,132,199,0.28)",
                }}
              >
                <p className="text-[#e2e8f0] text-sm">{scenario.q}</p>
              </div>
            </div>

            {/* AI response panel — same style as the app */}
            <div className="mt-2">
              <div className="mb-2 flex items-center gap-2">
                <Sparkles size={12} style={{ color: BRAND }} />
                <span className="text-[10px] font-bold uppercase tracking-[0.18em] text-[#9ca3af]">
                  AI Response
                </span>
              </div>
              <div
                className="rounded-2xl px-4 py-3 min-h-[84px]"
                style={{
                  background: "linear-gradient(160deg, #141c2c, #0f1522)",
                  border: "1px solid rgba(96,132,199,0.3)",
                }}
              >
                <p className="text-[#e5e7eb] text-sm leading-relaxed">
                  {visibleAIText}
                  {!isFading && !aiComplete && (
                    <motion.span
                      className="inline-block ml-1"
                      style={{ color: BRAND }}
                      animate={{ opacity: [0.25, 1, 0.25] }}
                      transition={{ duration: 0.8, repeat: Infinity }}
                    >
                      ▊
                    </motion.span>
                  )}
                </p>
              </div>

              {/* Quick-action chips appear once the response completes */}
              <motion.div
                animate={{ opacity: aiComplete && !isFading ? 1 : 0, y: aiComplete && !isFading ? 0 : 6 }}
                transition={{ duration: 0.35 }}
                className="mt-3 flex flex-wrap gap-2"
              >
                <ActionChip icon={AlignLeft} label="Elaborate" />
                <ActionChip icon={Lightbulb} label="Give Example" />
                <ActionChip icon={ArrowRight} label="Next Point" />
              </motion.div>
            </div>
          </motion.div>
        </div>
      </div>
    </div>
  );
}
