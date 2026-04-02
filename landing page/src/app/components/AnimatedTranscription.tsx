import { motion } from "framer-motion";
import { useState, useEffect } from "react";
import { Mic, Sparkles } from "lucide-react";

const transcriptLines = [
  { speaker: "Interviewer", text: "Tell me about your experience with AI systems.", time: 0 },
  { speaker: "You", text: "I've worked extensively with LLMs and neural networks...", time: 2, isUser: true },
  { speaker: "AI", text: "💡 Mention the GPT-4 integration project at your last company", time: 4, isAI: true },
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
    <div className="relative w-full max-w-md mx-auto">
      <div className="bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#1f1f1f] rounded-2xl p-6 shadow-[0_20px_60px_rgba(0,0,0,0.5)]">
        {/* Header */}
        <div className="flex items-center justify-between mb-6">
          <div className="flex items-center gap-2">
            <motion.div
              animate={{ scale: [1, 1.2, 1] }}
              transition={{ duration: 2, repeat: Infinity }}
            >
              <Mic className="text-[#f5a40d]" size={18} />
            </motion.div>
            <span className="text-[#f5a40d] uppercase tracking-wider" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
              Live Transcript
            </span>
          </div>
          <div className="flex gap-1">
            {[0, 1, 2].map((i) => (
              <motion.div
                key={i}
                className="w-1 h-4 bg-[#f5a40d] rounded-full"
                animate={{ scaleY: [0.5, 1, 0.5] }}
                transition={{ duration: 1, repeat: Infinity, delay: i * 0.2 }}
              />
            ))}
          </div>
        </div>

        {/* Transcript lines */}
        <div className="space-y-3">
          {transcriptLines.slice(0, visibleLines).map((line, i) => (
            <motion.div
              key={i}
              initial={{ opacity: 0, x: line.isUser ? 10 : -10 }}
              animate={{ opacity: 1, x: 0 }}
              transition={{ duration: 0.5 }}
              className={line.isAI ? "w-full" : ""}
            >
              {line.isAI ? (
                <div className="bg-[#f5a40d]/10 border border-[#f5a40d]/30 rounded-xl p-3 flex gap-2 items-start">
                  <Sparkles className="text-[#f5a40d] flex-shrink-0" size={16} />
                  <p className="text-[#f5a40d] text-sm leading-relaxed">{line.text}</p>
                </div>
              ) : (
                <div className={`flex flex-col gap-1 ${line.isUser ? "items-end" : "items-start"}`}>
                  <span className="text-[#6b7280] uppercase tracking-wide" style={{ fontSize: 'var(--label-small)' }}>
                    {line.speaker}
                  </span>
                  <div
                    className={`rounded-lg px-3 py-2 ${
                      line.isUser
                        ? "bg-[#f5a40d]/10 border border-[#f5a40d]/20"
                        : "bg-[#161616] border border-[#252525]"
                    }`}
                  >
                    <p className="text-[#d1d5db] text-sm">{line.text}</p>
                  </div>
                </div>
              )}
            </motion.div>
          ))}
        </div>
      </div>
    </div>
  );
}
