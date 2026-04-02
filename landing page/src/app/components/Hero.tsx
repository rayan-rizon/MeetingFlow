import { motion } from "motion/react";
import { ArrowRight, Apple, Star, Mic, Zap } from "lucide-react";

export function Hero() {
  return (
    <section className="relative min-h-screen flex flex-col items-center justify-center overflow-hidden bg-[#0a0a0a] pt-20">
      {/* Background radial glow */}
      <div className="absolute inset-0 pointer-events-none">
        <div
          className="absolute top-[-200px] left-1/2 -translate-x-1/2 w-[900px] h-[600px] rounded-full opacity-20"
          style={{
            background:
              "radial-gradient(ellipse at center, #f5a40d 0%, transparent 70%)",
          }}
        />
        <div className="absolute inset-0" style={{
          backgroundImage: `radial-gradient(circle at 1px 1px, rgba(245,164,13,0.06) 1px, transparent 0)`,
          backgroundSize: "40px 40px",
        }} />
      </div>

      <div className="relative z-10 max-w-7xl mx-auto px-6 text-center">
        {/* Badge */}
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.2, duration: 0.6 }}
          className="inline-flex items-center gap-2 bg-[#f5a40d]/10 border border-[#f5a40d]/30 rounded-full px-4 py-1.5 mb-8"
        >
          <span className="w-2 h-2 rounded-full bg-[#f5a40d] animate-pulse" />
          <span
            className="text-[#f5a40d]"
            style={{ fontSize: 'var(--label-large)', fontWeight: 700, letterSpacing: '0.05em' }}
          >
            AI-Powered Real-Time Meeting Assistant
          </span>
        </motion.div>

        {/* Headline */}
        <motion.h1
          initial={{ opacity: 0, y: 30 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.35, duration: 0.7 }}
          className="text-white mb-6"
          style={{
            fontWeight: 800,
            fontSize: 'clamp(2.25rem, 6vw, 3.5rem)',
            lineHeight: 1.1,
            letterSpacing: '-0.02em',
          }}
        >
          Never Miss a Beat{" "}
          <br />
          <span
            style={{
              background: "linear-gradient(135deg, #f5a40d 0%, #fac842 40%, #f5a40d 100%)",
              WebkitBackgroundClip: "text",
              WebkitTextFillColor: "transparent",
              backgroundClip: "text",
            }}
          >
            In Any Meeting
          </span>
        </motion.h1>

        {/* Subheadline */}
        <motion.p
          initial={{ opacity: 0, y: 30 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.5, duration: 0.7 }}
          className="text-[#9ca3af] max-w-2xl mx-auto mb-10"
          style={{
            fontSize: 'clamp(0.875rem, 2vw, 1rem)',
            fontWeight: 400,
            lineHeight: 1.6,
            letterSpacing: '0.01em',
          }}
        >
          MeetingFlow listens, transcribes, and generates AI-powered contextual responses in real time — 
          tailored to your professional profile. Win your next interview, pitch, or board presentation.
        </motion.p>

        {/* CTA Buttons */}
        <motion.div
          initial={{ opacity: 0, y: 30 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.65, duration: 0.7 }}
          className="flex flex-col sm:flex-row items-center justify-center gap-4 mb-16"
        >
          <button
            className="group relative flex items-center justify-center gap-2.5 w-full sm:w-auto px-6 py-3 rounded-xl text-black overflow-hidden transition-transform hover:scale-105 active:scale-95"
            style={{
              background: "linear-gradient(135deg, #fac842 0%, #f5a40d 100%)",
              fontWeight: 700,
              fontSize: "var(--body-large)",
              boxShadow: "0 10px 30px rgba(245,164,13,0.3)",
            }}
          >
            <div className="absolute inset-0 bg-white/20 translate-y-full group-hover:translate-y-0 transition-transform duration-300" />
            <Apple size={20} className="relative z-10" />
            <span className="relative z-10">Download for macOS</span>
            <ArrowRight
              size={18}
              className="relative z-10 transition-transform group-hover:translate-x-1"
            />
          </button>
          <button
            className="flex items-center justify-center gap-2.5 w-full sm:w-auto px-6 py-3 rounded-xl border border-[#2a2a2a] text-white hover:border-[#f5a40d]/50 hover:bg-[#f5a40d]/5 transition-all duration-300 group"
            style={{ fontWeight: 600, fontSize: "var(--body-large)" }}
          >
            Watch Demo
            <span className="w-7 h-7 rounded-full bg-[#2a2a2a] group-hover:bg-[#f5a40d]/20 flex items-center justify-center transition-colors">
              <span className="w-0 h-0 border-t-[5px] border-t-transparent border-b-[5px] border-b-transparent border-l-[8px] border-l-[#f5a40d] ml-0.5" />
            </span>
          </button>
        </motion.div>

        {/* Social proof */}
        <motion.div
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          transition={{ delay: 0.85, duration: 0.7 }}
          className="flex flex-col sm:flex-row items-center justify-center gap-6 mb-16"
        >
          <div className="flex -space-x-2">
            {[
              "https://images.unsplash.com/photo-1494790108377-be9c29b29330?w=80&h=80&fit=crop",
              "https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d?w=80&h=80&fit=crop",
              "https://images.unsplash.com/photo-1573496359142-b8d87734a5a2?w=80&h=80&fit=crop",
              "https://images.unsplash.com/photo-1500648767791-00dcc994a43e?w=80&h=80&fit=crop",
            ].map((src, i) => (
              <img
                key={i}
                src={src}
                alt="User"
                className="w-9 h-9 rounded-full border-2 border-[#0a0a0a] object-cover"
              />
            ))}
          </div>
          <div className="flex flex-col items-start gap-0.5">
            <div className="flex items-center gap-1">
              {Array.from({ length: 5 }).map((_, i) => (
                <Star key={i} size={13} className="fill-[#f5a40d] text-[#f5a40d]" />
              ))}
            </div>
            <span
              className="text-[#6b7280] text-sm"
              style={{ fontFamily: "'Inter', sans-serif" }}
            >
              Trusted by <span className="text-white">2,400+</span> professionals
            </span>
          </div>
        </motion.div>

        {/* App screenshot mockup */}
        <motion.div
          initial={{ opacity: 0, y: 60, scale: 0.95 }}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          transition={{ delay: 0.9, duration: 1, ease: "easeOut" }}
          className="relative mx-auto"
          style={{ maxWidth: "1000px" }}
        >
          {/* Glow under mockup */}
          <div
            className="absolute bottom-0 left-1/2 -translate-x-1/2 w-4/5 h-32 opacity-30 blur-[80px]"
            style={{ background: "linear-gradient(90deg, #f5a40d, #f5a40d)" }}
          />
          <div
            className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-full h-full opacity-20 blur-[100px]"
            style={{ background: "radial-gradient(circle, rgba(245,164,13,0.4) 0%, transparent 60%)" }}
          />

          {/* macOS window chrome */}
          <div className="relative rounded-2xl overflow-hidden border border-[#2a2a2a] bg-[#0a0a0a]/80 backdrop-blur-xl" style={{ boxShadow: "0 40px 120px rgba(0,0,0,0.8), 0 0 0 1px rgba(245,164,13,0.15)" }}>
            {/* Title bar */}
            <div className="bg-[#161616]/80 backdrop-blur px-4 py-3 flex items-center gap-2 border-b border-[#222]">
              <div className="flex gap-2">
                <div className="w-3 h-3 rounded-full bg-[#ff5f57] border border-white/10" />
                <div className="w-3 h-3 rounded-full bg-[#febc2e] border border-white/10" />
                <div className="w-3 h-3 rounded-full bg-[#28c840] border border-white/10" />
              </div>
              <div className="flex-1 flex justify-center">
                <div className="flex items-center gap-2 bg-gradient-to-r from-[#1f1f1f] to-[#161616] border border-[#2a2a2a] shadow-inner rounded-md px-4 py-1.5">
                  <div className="w-2 h-2 rounded-full bg-[#f5a40d] shadow-[0_0_8px_#f5a40d] animate-pulse" />
                  <span className="text-[#9ca3af] text-xs font-medium tracking-wide" style={{ fontFamily: "'Inter', sans-serif" }}>
                    MeetingFlow • Listening...
                  </span>
                </div>
              </div>
            </div>

            {/* App UI mockup */}
            <div className="p-6 flex gap-6" style={{ minHeight: "380px" }}>
              {/* Left panel - Transcript */}
              <div className="flex-1 bg-gradient-to-b from-[#0f0f0f] to-[#0a0a0a] rounded-xl border border-[#1f1f1f] p-5 shadow-inner">
                <div className="flex items-center justify-between mb-6">
                  <div className="flex items-center gap-2">
                    <Mic className="text-[#f5a40d]" size={16} />
                    <span className="text-[#f5a40d] text-xs uppercase tracking-[0.15em]" style={{ fontFamily: "'Inter', sans-serif", fontWeight: 700 }}>Live Transcript</span>
                  </div>
                  <span className="text-[#4b5563] text-xs font-medium" style={{ fontFamily: "'Inter', sans-serif" }}>04:12</span>
                </div>
                <div className="space-y-4">
                  {[
                    { speaker: "Interviewer", text: "Can you walk me through your experience with system design?", time: "02:14" },
                    { speaker: "You", text: "Absolutely. In my last role at Acme Corp...", time: "02:18", isUser: true },
                    { speaker: "Interviewer", text: "How did you handle the scalability challenges specifically?", time: "02:45" },
                  ].map((msg, i) => (
                    <motion.div 
                      key={i} 
                      initial={{ opacity: 0, x: msg.isUser ? 10 : -10 }}
                      animate={{ opacity: 1, x: 0 }}
                      transition={{ delay: 1 + (i * 0.2) }}
                      className={`flex flex-col gap-1 ${msg.isUser ? "items-end" : "items-start"}`}
                    >
                      <span className="text-[#6b7280] text-[10px] font-medium tracking-wide uppercase" style={{ fontFamily: "'Inter', sans-serif" }}>
                        {msg.speaker} • {msg.time}
                      </span>
                      <div
                        className={`rounded-xl px-4 py-3 max-w-[85%] ${
                          msg.isUser
                            ? "bg-gradient-to-br from-[#f5a40d]/10 to-[#f5a40d]/5 border border-[#f5a40d]/20"
                            : "bg-[#161616] border border-[#252525]"
                        }`}
                      >
                        <p className="text-[#d1d5db] text-sm" style={{ fontFamily: "'Inter', sans-serif", lineHeight: 1.6 }}>
                          {msg.text}
                        </p>
                      </div>
                    </motion.div>
                  ))}
                  {/* Typing indicator */}
                  <div className="flex items-center gap-2 mt-4 ml-2">
                    <div className="flex gap-1">
                      {[0, 1, 2].map((i) => (
                        <div
                          key={i}
                          className="w-1.5 h-1.5 rounded-full bg-[#f5a40d]"
                          style={{ animation: `bounce 1s infinite ${i * 0.15}s` }}
                        />
                      ))}
                    </div>
                    <span className="text-[#6b7280] text-xs font-medium" style={{ fontFamily: "'Inter', sans-serif" }}>Transcribing...</span>
                  </div>
                </div>
              </div>

              {/* Right panel - AI Response */}
              <div className="w-80 bg-gradient-to-b from-[#111] to-[#0a0a0a] rounded-xl border border-[#f5a40d]/30 p-5 flex flex-col shadow-[0_0_30px_rgba(245,164,13,0.05)] relative overflow-hidden">
                <div className="absolute top-0 left-0 w-full h-1 bg-gradient-to-r from-[#f5a40d] to-[#f5a40d]" />
                
                <div className="flex items-center justify-between mb-5 mt-1">
                  <div className="flex items-center gap-2">
                    <div className="w-6 h-6 rounded bg-gradient-to-br from-[#f5a40d] to-[#f5a40d] flex items-center justify-center shadow-lg shadow-[#f5a40d]/20">
                      <span className="text-black text-xs font-bold">✦</span>
                    </div>
                    <span className="text-white text-sm font-bold tracking-wide" style={{ fontFamily: "'Inter', sans-serif" }}>AI Suggestion</span>
                  </div>
                  <div className="flex items-center gap-1.5 bg-[#1a1a1a] px-2 py-1 rounded border border-[#2a2a2a]">
                    <Zap size={10} className="text-[#f5a40d]" />
                    <span className="text-[#9ca3af] text-[10px] font-medium" style={{ fontFamily: "'Inter', sans-serif" }}>2.1s</span>
                  </div>
                </div>
                <div className="flex-1 space-y-4">
                  <motion.p 
                    initial={{ opacity: 0 }}
                    animate={{ opacity: 1 }}
                    transition={{ delay: 2, duration: 1 }}
                    className="text-[#f3f4f6] text-sm leading-relaxed" style={{ fontFamily: "'Inter', sans-serif" }}
                  >
                    "At Acme Corp, I designed a microservices architecture serving 50M+ requests/day. We implemented horizontal pod autoscaling and Redis caching to handle 10x traffic spikes during peak hours — achieving 99.97% uptime."
                  </motion.p>
                  <div className="h-px bg-gradient-to-r from-transparent via-[#2a2a2a] to-transparent my-4" />
                  <motion.div 
                    initial={{ opacity: 0, y: 10 }}
                    animate={{ opacity: 1, y: 0 }}
                    transition={{ delay: 2.5, duration: 0.5 }}
                    className="bg-[#f5a40d]/5 border border-[#f5a40d]/10 rounded-lg p-3 flex gap-3"
                  >
                    <span className="text-lg">💡</span>
                    <p className="text-[#9ca3af] text-xs leading-relaxed" style={{ fontFamily: "'Inter', sans-serif" }}>
                      Mention the migration from monolith and cost savings achieved (reduced AWS bill by 30%).
                    </p>
                  </motion.div>
                </div>
                <div className="flex gap-3 mt-6">
                  <button className="flex-1 py-2 rounded-lg text-xs font-medium border border-[#2a2a2a] text-[#9ca3af] hover:text-white hover:border-[#4b5563] transition-colors" style={{ fontFamily: "'Inter', sans-serif" }}>Regenerate</button>
                  <button className="flex-1 py-2 rounded-lg text-xs font-bold bg-gradient-to-r from-[#f5a40d] to-[#f5a40d] text-black shadow-lg shadow-[#f5a40d]/20 hover:shadow-[#f5a40d]/40 transition-shadow" style={{ fontFamily: "'Inter', sans-serif" }}>Copy Script</button>
                </div>
              </div>
            </div>

            {/* Bottom status bar */}
            <div className="bg-[#0a0a0a]/90 backdrop-blur-md border-t border-[#1a1a1a] px-6 py-2.5 flex items-center justify-between">
              <div className="flex items-center gap-5">
                <div className="flex items-center gap-1.5">
                  <div className="w-2 h-2 rounded-full bg-green-500" />
                  <span className="text-[#6b7280] text-xs font-medium" style={{ fontFamily: "'Inter', sans-serif" }}>Gemini Pro 1.5</span>
                </div>
                <div className="flex items-center gap-1.5">
                  <span className="text-[#6b7280] text-xs font-medium" style={{ fontFamily: "'Inter', sans-serif" }}>🌐 EN</span>
                </div>
              </div>
              <div className="flex items-center gap-2 bg-[#f5a40d]/10 px-3 py-1 rounded-full border border-[#f5a40d]/20">
                <span className="text-[#f5a40d] text-xs font-bold" style={{ fontFamily: "'Inter', sans-serif" }}>⚡ 1,240 credits</span>
              </div>
            </div>
          </div>
        </motion.div>
      </div>

      <style>{`
        @keyframes bounce {
          0%, 60%, 100% { transform: translateY(0); }
          30% { transform: translateY(-4px); }
        }
      `}</style>
    </section>
  );
}