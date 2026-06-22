import { motion, useInView } from "framer-motion";
import { useRef } from "react";
import { MicAnim, FileAnim, CpuAnim, EyeAnim } from "./animations/StepIcons";

const steps = [
  {
    icon: MicAnim,
    number: "01",
    title: "Listen",
    description:
      "MeetingFlow continuously captures meeting audio using local voice activity detection, minimizing latency while prioritizing your privacy.",
    detail: "Local VAD processing • Noise reduction • Multi-language support",
    color: "#fed104",
  },
  {
    icon: FileAnim,
    number: "02",
    title: "Transcribe",
    description:
      "Powered by Whisper AI, speech is converted to text in real time. Cloud transcription adds precision for complex terminology.",
    detail: "OpenAI Whisper • 10+ languages • Real-time streaming",
    color: "#fac842",
  },
  {
    icon: CpuAnim,
    number: "03",
    title: "Generate",
    description:
      "Gemini models craft contextual responses tailored to your resume, target role, and the conversation history — arriving in 2–3 seconds.",
    detail: "Gemini Pro/Flash • Context-aware • Conversation memory",
    color: "#fed104",
  },
  {
    icon: EyeAnim,
    number: "04",
    title: "Display",
    description:
      "Overlay suggestions appear instantly — discreet, on-screen prompts you can read during the conversation without breaking eye contact.",
    detail: "Floating overlay • One-click copy • Regenerate on demand",
    color: "#fed104",
  },
];

function StepCard({ step, index }: { step: typeof steps[0]; index: number }) {
  const ref = useRef(null);
  const inView = useInView(ref, { once: true, margin: "-80px" });
  const Icon = step.icon;

  return (
    <motion.div
      ref={ref}
      initial={{ opacity: 0, y: 50 }}
      animate={inView ? { opacity: 1, y: 0 } : {}}
      transition={{ duration: 0.6, delay: index * 0.15, ease: "easeOut" }}
      className="relative group"
    >
      {/* Connector line (not on last) */}
      {index < steps.length - 1 && (
        <div className="hidden lg:block absolute top-10 left-[calc(100%_+_0px)] w-full h-px z-0">
          <div
            className="h-px w-full"
            style={{
              background:
                "linear-gradient(to right, rgba(254,209,4,0.4), rgba(254,209,4,0.05))",
            }}
          />
        </div>
      )}

      <div
        className="relative z-10 bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#1f1f1f] rounded-3xl p-8 hover:border-[#fed104]/40 transition-all duration-500 cursor-default group-hover:-translate-y-2"
        style={{
          boxShadow: "0 10px 40px rgba(0,0,0,0.5)",
        }}
        onMouseEnter={(e) => {
          (e.currentTarget as HTMLElement).style.boxShadow =
            "0 20px 60px rgba(254,209,4,0.12)";
        }}
        onMouseLeave={(e) => {
          (e.currentTarget as HTMLElement).style.boxShadow = "0 10px 40px rgba(0,0,0,0.5)";
        }}
      >
        {/* Step number */}
        <div className="flex items-center justify-between mb-8">
          <div
            className="w-14 h-14 rounded-2xl flex items-center justify-center shadow-inner relative overflow-hidden"
            style={{ background: `linear-gradient(135deg, ${step.color}25, ${step.color}05)`, border: `1px solid ${step.color}30` }}
          >
            <Icon color={step.color} />
            <motion.div 
               className="absolute inset-0 bg-white/5 opacity-0 group-hover:opacity-100 transition-opacity pointer-events-none"
               animate={{ x: ['-100%', '100%'] }}
               transition={{ duration: 1.5, repeat: Infinity, ease: 'linear' }}
            />
          </div>
          <span
            className="text-[#1a1a1a] transition-colors duration-500 group-hover:text-[#2a2a2a]"
            style={{
              fontWeight: 800,
              fontSize: "3rem",
              lineHeight: 1,
            }}
          >
            {step.number}
          </span>
        </div>

        <h3
          className="text-white mb-3"
          style={{
            fontWeight: 700,
            fontSize: 'var(--headline-small)',
            letterSpacing: '-0.01em',
          }}
        >
          {step.title}
        </h3>
        <p
          className="text-[#8a8f98] mb-6"
          style={{ fontSize: 'var(--body-medium)', lineHeight: 1.6, letterSpacing: '0.01em' }}
        >
          {step.description}
        </p>
        <div className="flex flex-wrap gap-2">
          {step.detail.split(" • ").map((tag) => (
            <span
              key={tag}
              className="px-3 py-1.5 rounded-md bg-[#161616] border border-[#252525] text-[#6b7280]"
              style={{ fontSize: 'var(--label-medium)', fontWeight: 500, letterSpacing: '0.05em' }}
            >
              {tag}
            </span>
          ))}
        </div>
      </div>
    </motion.div>
  );
}

export function HowItWorks() {
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });

  return (
    <section id="how-it-works" className="bg-[#0a0a0a] py-28 px-6">
      <div className="max-w-7xl mx-auto">
        <motion.div
          ref={titleRef}
          initial={{ opacity: 0, y: 30 }}
          animate={titleInView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.6 }}
          className="text-center mb-16"
        >
          <span
            className="text-[#fed104] uppercase block mb-4"
            style={{ fontSize: 'var(--label-large)', fontWeight: 500, letterSpacing: '0.2em' }}
          >
            How It Works
          </span>
          <h2
            className="text-white"
            style={{
              fontWeight: 800,
              fontSize: 'clamp(1.75rem, 4vw, 2.75rem)',
              lineHeight: 1.1,
              letterSpacing: '-0.02em',
            }}
          >
            Four steps to{" "}
            <span style={{
              background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
              WebkitBackgroundClip: "text",
              WebkitTextFillColor: "transparent",
              backgroundClip: "text",
            }}>
              perfect responses
            </span>
          </h2>
          <p
            className="text-[#6b7280] mt-4 max-w-xl mx-auto"
            style={{ fontSize: 'var(--body-large)', lineHeight: 1.6, letterSpacing: '0.01em' }}
          >
            Our pipeline processes audio locally first, then intelligently routes to AI models — 
            delivering suggestions before the conversation moves on.
          </p>
        </motion.div>

        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-5">
          {steps.map((step, i) => (
            <StepCard key={step.number} step={step} index={i} />
          ))}
        </div>

        {/* Timeline bar */}
        <motion.div
          initial={{ opacity: 0, scaleX: 0 }}
          whileInView={{ opacity: 1, scaleX: 1 }}
          viewport={{ once: true }}
          transition={{ duration: 1.2, delay: 0.5 }}
          className="mt-12 mx-auto max-w-2xl"
        >
          <div className="flex items-center justify-between mb-2">
            <span className="text-[#4b5563] text-xs" style={{ fontFamily: "var(--font-body)" }}>Meeting starts</span>
            <span className="text-[#fed104] text-xs" style={{ fontFamily: "var(--font-body)" }}>Response in ~2-3s</span>
          </div>
          <div className="h-1.5 bg-[#1a1a1a] rounded-full overflow-hidden">
            <motion.div
              className="h-full rounded-full"
              style={{
                background: "linear-gradient(to right, #fff5b8, #fed104, #c69400)",
              }}
              initial={{ width: "0%" }}
              whileInView={{ width: "100%" }}
              viewport={{ once: true }}
              transition={{ duration: 2, delay: 0.8, ease: "easeOut" }}
            />
          </div>
          <div className="flex justify-between mt-1">
            {["Audio Capture", "VAD", "Transcription", "AI Generation", "Display"].map((label) => (
              <span key={label} className="text-[#2d2d2d] text-xs hidden sm:block" style={{ fontFamily: "var(--font-body)" }}>
                {label}
              </span>
            ))}
          </div>
        </motion.div>
      </div>
    </section>
  );
}