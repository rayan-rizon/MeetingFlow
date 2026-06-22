import { motion } from "framer-motion";
import { ArrowRight, Star, Mic, Zap } from "lucide-react";
import { VoiceWave, FluidWave } from "./animations/VoiceWave";
import { AIProcessingNode } from "./animations/AIProcessingNode";
import { MicAnim } from "./animations/StepIcons";

function AppleIcon({ size = 20, className = "" }: { size?: number; className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="currentColor"
      className={className}
      xmlns="http://www.w3.org/2000/svg"
    >
      <path d="M14.8 3.2c1-1.2 1.2-2.7 1-3.2-1 0-2.2.7-2.9 1.5-.9 1.2-1.1 2.6-.9 3 .6.2 2-.3 2.8-1.3ZM9.2 20c1.2 0 1.6-.8 3.2-.8 1.5 0 1.8.8 3.1.8s2.3-1.2 3-2.5c1-1.4 1.3-2.8 1.4-2.8 0 0-2.6-1.2-2.6-4.1 0-2.5 2-3.7 2.1-3.8a4.5 4.5 0 0 0-3.9-2c-1.4 0-2.6.8-3.4.8-.8 0-1.9-.8-3.2-.8-2.3 0-4.8 2-4.8 6 0 2.3 1 4.8 2 6.5 1 1.5 1.9 2.7 3 2.7Z" />
    </svg>
  );
}

export function Hero() {
  return (
    <section className="relative min-h-screen flex flex-col items-center justify-center overflow-hidden bg-[#0a0a0a] pt-20">
      {/* Background radial glow */}
      <div className="absolute inset-0 pointer-events-none">
        <div
          className="absolute top-[-200px] left-1/2 -translate-x-1/2 w-[900px] h-[600px] rounded-full opacity-20"
          style={{
            background:
              "radial-gradient(ellipse at center, #fed104 0%, transparent 70%)",
          }}
        />
        <div className="absolute inset-0" style={{
          backgroundImage: `radial-gradient(circle at 1px 1px, rgba(254,209,4,0.06) 1px, transparent 0)`,
          backgroundSize: "40px 40px",
        }} />
        <div className="absolute top-[20%] left-0 w-full opacity-30 pointer-events-none">
          <FluidWave />
        </div>
      </div>

      <div className="relative z-10 max-w-7xl mx-auto px-6 text-center">
        {/* Badge */}
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.2, duration: 0.6 }}
          className="inline-flex items-center gap-2 glass-sm border-[#fed104]/30 rounded-full px-4 py-1.5 mb-8"
        >
          <span className="w-2 h-2 rounded-full bg-[#fed104] animate-pulse" />
          <span
            className="text-[#fed104]"
            style={{ fontSize: 'var(--label-large)', fontWeight: 500, letterSpacing: '0.05em', fontFamily: 'var(--font-body)' }}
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
            fontWeight: 700,
            fontSize: 'clamp(2.25rem, 6vw, 3.5rem)',
            lineHeight: 1.1,
            letterSpacing: '-0.02em',
            fontFamily: 'var(--font-display)',
          }}
        >
          Never Miss a Beat{" "}
          <br />
          <span
            style={{
              background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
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
            fontFamily: 'var(--font-body)',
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
            className="group relative flex items-center justify-center gap-2.5 w-full sm:w-auto px-6 py-3 rounded-xl text-black overflow-hidden transition-all hover:scale-105 active:scale-95"
            style={{
              background: "linear-gradient(135deg, #fed104 0%, #c69400 100%)",
              fontWeight: 700,
              fontSize: "var(--body-large)",
              boxShadow: "0 10px 30px rgba(254,209,4,0.3), inset 0 1px rgba(255,255,255,0.4)",
            }}
          >
            <div className="absolute inset-0 bg-white/20 translate-y-full group-hover:translate-y-0 transition-transform duration-300" />
            <AppleIcon size={20} className="relative z-10" />
            <span className="relative z-10">Download for macOS</span>
            <ArrowRight
              size={18}
              className="relative z-10 transition-transform group-hover:translate-x-1"
            />
          </button>
          <button
            className="flex items-center justify-center gap-2.5 w-full sm:w-auto px-6 py-3 rounded-xl border border-[#2a2a2a] text-white glass-sm hover:border-[#fed104]/50 transition-all duration-300 group"
            style={{ fontWeight: 600, fontSize: "var(--body-large)" }}
          >
            Watch Demo
            <span className="w-7 h-7 rounded-full bg-[#2a2a2a] group-hover:bg-[#fed104]/20 flex items-center justify-center transition-colors">
              <span className="w-0 h-0 border-t-[5px] border-t-transparent border-b-[5px] border-b-transparent border-l-[8px] border-l-[#fed104] ml-0.5" />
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
                <Star key={i} size={13} className="fill-[#fed104] text-[#fed104]" />
              ))}
            </div>
            <span
              className="text-[#6b7280] text-sm"
              style={{ fontFamily: "var(--font-body)" }}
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
            style={{ background: "linear-gradient(90deg, #fed104, #c69400)" }}
          />
          <div
            className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-full h-full opacity-20 blur-[100px]"
            style={{ background: "radial-gradient(circle, rgba(254,209,4,0.4) 0%, transparent 60%)" }}
          />

          {/* macOS window chrome */}
          <div className="relative rounded-2xl overflow-hidden glass-card border-[#2a2a2a]" style={{ boxShadow: "0 40px 120px rgba(0,0,0,0.8), 0 0 0 1px rgba(254,209,4,0.15)" }}>
            {/* Title bar */}
            <div className="glass-sm px-4 py-3 flex items-center gap-2 border-b border-[#222]">
              <div className="flex gap-2">
                <div className="w-3 h-3 rounded-full bg-[#ff5f57] border border-white/10" />
                <div className="w-3 h-3 rounded-full bg-[#febc2e] border border-white/10" />
                <div className="w-3 h-3 rounded-full bg-[#28c840] border border-white/10" />
              </div>
              <div className="flex-1 flex justify-center">
                <div className="flex items-center gap-2 bg-gradient-to-r from-[#1f1f1f] to-[#161616] border border-[#2a2a2a] shadow-inner rounded-md px-4 py-1.5">
                  <div className="w-2 h-2 rounded-full bg-[#fed104] shadow-[0_0_8px_#fed104] animate-pulse" />
                  <span className="text-[#9ca3af] text-xs font-medium tracking-wide" style={{ fontFamily: 'var(--font-body)' }}>
                    MeetingFlow • Listening...
                  </span>
                </div>
              </div>
            </div>

            {/* App UI mockup */}
            <div className="p-6 flex gap-6" style={{ minHeight: "380px" }}>
              {/* Left panel - Transcript */}
              <div className="flex-1 glass border-[#1f1f1f] rounded-xl p-5 shadow-inner">
                <div className="flex items-center justify-between mb-6">
                  <div className="flex items-center gap-2">
                    <div className="scale-75 -ml-2">
                      <MicAnim />
                    </div>
                    <span className="text-[#fed104] text-xs uppercase tracking-[0.15em]" style={{ fontFamily: 'var(--font-body)', fontWeight: 700 }}>Live Transcript</span>
                  </div>
                  <span className="text-[#4b5563] text-xs font-medium" style={{ fontFamily: 'var(--font-body)' }}>04:12</span>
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
                      <span className="text-[#6b7280] text-[10px] font-medium tracking-wide uppercase" style={{ fontFamily: 'var(--font-body)' }}>
                        {msg.speaker} • {msg.time}
                      </span>
                      <div
                        className={`rounded-xl px-4 py-3 max-w-[85%] ${
                          msg.isUser
                            ? "bg-gradient-to-br from-[#fed104]/10 to-[#fed104]/5 border border-[#fed104]/20"
                            : "bg-[#161616] border border-[#252525]"
                        }`}
                      >
                        <p className="text-[#d1d5db] text-sm" style={{ fontFamily: 'var(--font-body)', lineHeight: 1.6 }}>
                          {msg.text}
                        </p>
                      </div>
                    </motion.div>
                  ))}
                  {/* Typing indicator */}
                  <div className="flex items-center gap-4 mt-6 ml-1">
                    <VoiceWave />
                    <span className="text-[#fed104]/70 text-xs font-bold tracking-widest uppercase italic" style={{ fontFamily: 'var(--font-body)' }}>Active Listening...</span>
                  </div>
                </div>
              </div>

              {/* Right panel - AI Response */}
              <div className="w-80 glass border-[#fed104]/30 rounded-xl p-5 flex flex-col shadow-[0_0_30px_rgba(254,209,4,0.05)] relative overflow-hidden">
                <div className="absolute top-0 left-0 w-full h-1 bg-gradient-to-r from-[#fed104] to-[#c69400]" />
                
                <div className="flex items-center justify-between mb-5 mt-1">
                  <div className="flex items-center gap-3">
                    <AIProcessingNode />
                    <span className="text-white text-sm font-bold tracking-wide" style={{ fontFamily: 'var(--font-body)' }}>AI Suggestion</span>
                  </div>
                  <div className="flex items-center gap-1.5 bg-[#1a1a1a] px-2 py-1 rounded border border-[#2a2a2a]">
                    <Zap size={10} className="text-[#fed104]" />
                    <span className="text-[#9ca3af] text-[10px] font-medium" style={{ fontFamily: 'var(--font-body)' }}>2.1s</span>
                  </div>
                </div>
                <div className="flex-1 space-y-4">
                  <motion.p 
                    initial={{ opacity: 0 }}
                    animate={{ opacity: 1 }}
                    transition={{ delay: 2, duration: 1 }}
                    className="text-[#f3f4f6] text-sm leading-relaxed" style={{ fontFamily: 'var(--font-body)' }}
                  >
                    "At Acme Corp, I designed a microservices architecture serving 50M+ requests/day. We implemented horizontal pod autoscaling and Redis caching to handle 10x traffic spikes during peak hours — achieving 99.97% uptime."
                  </motion.p>
                  <div className="h-px bg-gradient-to-r from-transparent via-[#2a2a2a] to-transparent my-4" />
                  <motion.div 
                    initial={{ opacity: 0, y: 10 }}
                    animate={{ opacity: 1, y: 0 }}
                    transition={{ delay: 2.5, duration: 0.5 }}
                    className="bg-[#fed104]/5 border border-[#fed104]/10 rounded-lg p-3 flex gap-3"
                  >
                    <span className="text-lg">💡</span>
                    <p className="text-[#9ca3af] text-xs leading-relaxed" style={{ fontFamily: 'var(--font-body)' }}>
                      Mention the migration from monolith and cost savings achieved (reduced AWS bill by 30%).
                    </p>
                  </motion.div>
                </div>
                <div className="flex gap-3 mt-6">
                  <button className="flex-1 py-2 rounded-lg text-xs font-medium border border-[#2a2a2a] text-[#9ca3af] hover:text-white hover:border-[#4b5563] transition-colors" style={{ fontFamily: 'var(--font-body)' }}>Regenerate</button>
                  <button className="flex-1 py-2 rounded-lg text-xs font-bold bg-gradient-to-r from-[#fed104] to-[#c69400] text-black shadow-lg shadow-[#fed104]/20 hover:shadow-[#fed104]/40 transition-shadow" style={{ fontFamily: 'var(--font-body)' }}>Copy Script</button>
                </div>
              </div>
            </div>

            {/* Bottom status bar */}
            <div className="glass-sm border-t border-[#1a1a1a] px-6 py-2.5 flex items-center justify-between">
              <div className="flex items-center gap-5">
                <div className="flex items-center gap-1.5">
                  <div className="w-2 h-2 rounded-full bg-green-500" />
                  <span className="text-[#6b7280] text-xs font-medium" style={{ fontFamily: "var(--font-body)" }}>Gemini Pro 1.5</span>
                </div>
                <div className="flex items-center gap-1.5">
                  <span className="text-[#6b7280] text-xs font-medium" style={{ fontFamily: "var(--font-body)" }}>🌐 EN</span>
                </div>
              </div>
              <div className="flex items-center gap-2 bg-[#fed104]/10 px-3 py-1 rounded-full border border-[#fed104]/20">
                <span className="text-[#fed104] text-xs font-bold" style={{ fontFamily: 'var(--font-body)' }}>⚡ 1,240 credits</span>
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