"use client";

import { motion, AnimatePresence } from "framer-motion";
import { useState, useEffect } from "react";
import { Mic, Sparkles } from "lucide-react";

const transcriptLines = [
  { id: 1, speaker: "Speaker", text: "How are we looking on the Q3 product launch timeline?", time: 0 },
  { id: 2, speaker: "You", text: "We're wrapping up the beta testing phase now. Everything is on track for next month.", time: 2, isUser: true },
  { id: 3, speaker: "AI", text: "💡 Mention the pending security audit to ensure no blockers.", time: 4, isAI: true },
];

export function AnimatedTranscription() {
  const [visibleLines, setVisibleLines] = useState(0);

  useEffect(() => {
    const interval = setInterval(() => {
      setVisibleLines((prev) => (prev < transcriptLines.length ? prev + 1 : 0));
    }, 3000);
    return () => clearInterval(interval);
  }, []);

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
              <Mic className="text-[#f6a50d]" size={18} />
            </motion.div>
            <span className="text-[#f6a50d] uppercase tracking-wider" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
              Live Transcript
            </span>
          </div>
          <div className="flex gap-1">
            {[0, 1, 2].map((i) => (
              <motion.div
                key={i}
                className="w-1 h-4 bg-[#f6a50d] rounded-full"
                animate={{ scaleY: [0.5, 1, 0.5] }}
                transition={{ duration: 1, repeat: Infinity, delay: i * 0.2 }}
              />
            ))}
          </div>
        </div>

        {/* Transcript lines */}
        <div className="space-y-3 flex-1 relative">
          <AnimatePresence>
            {transcriptLines.slice(0, visibleLines).map((line) => (
              <motion.div
                key={line.id}
                initial={{ opacity: 0, y: 10, scale: 0.95 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                exit={{ opacity: 0, scale: 0.95 }}
                transition={{ duration: 0.4 }}
                className={line.isAI ? "w-full" : ""}
              >
                {line.isAI ? (
                  <div className="bg-[#f6a50d]/10 border border-[#f6a50d]/30 rounded-xl p-3 flex gap-2 items-start mt-2">
                    <Sparkles className="text-[#f6a50d] flex-shrink-0 mt-0.5" size={16} />
                    <p className="text-[#f6a50d] text-sm leading-relaxed">{line.text}</p>
                  </div>
                ) : (
                  <div className={`flex flex-col gap-1 ${line.isUser ? "items-end" : "items-start"}`}>
                    <span className="text-[#6b7280] uppercase tracking-wide" style={{ fontSize: 'var(--label-small)' }}>
                      {line.speaker}
                    </span>
                    <div
                      className={`rounded-lg px-3 py-2 ${
                        line.isUser
                          ? "bg-[#f6a50d]/10 border border-[#f6a50d]/20"
                          : "bg-[#161616] border border-[#252525]"
                      }`}
                    >
                      <p className="text-[#d1d5db] text-sm">{line.text}</p>
                    </div>
                  </div>
                )}
              </motion.div>
            ))}
          </AnimatePresence>
        </div>
      </div>
    </div>
  );
}
