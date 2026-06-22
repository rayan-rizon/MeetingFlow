import { motion, useInView } from "framer-motion";
import { useRef, useState } from "react";
import { Lock, ShieldCheck, EyeOff, Server, Key, UserCheck } from "lucide-react";

const privacyPoints = [
  {
    icon: Lock,
    title: "End-to-End Encryption",
    description:
      "All transcripts and user context are encrypted at rest and in transit using AES-256. Your data is never stored in plaintext.",
  },
  {
    icon: Server,
    title: "Local-First Processing",
    description:
      "Audio is processed locally using on-device Voice Activity Detection before any data leaves your Mac. Minimal exposure by design.",
  },
  {
    icon: ShieldCheck,
    title: "Row-Level Security",
    description:
      "Database access is strictly isolated per user account. No cross-account data leakage is architecturally possible.",
  },
  {
    icon: EyeOff,
    title: "Zero Third-Party Sharing",
    description:
      "We do not sell, share, or broker your data with any third party. Your professional context stays between you and our servers.",
  },
  {
    icon: Key,
    title: "You Own Your Data",
    description:
      "Export or delete your account and all associated data at any time. Full GDPR and CCPA compliance out of the box.",
  },
  {
    icon: UserCheck,
    title: "Role-Based Access",
    description:
      "Team plans enforce strict permission controls. Admins decide who sees what — and audit logs track every action.",
  },
];

const itemVariants = {
  hidden: { opacity: 0, y: 30 },
  visible: {
    opacity: 1,
    y: 0,
    transition: {
      type: "spring",
      stiffness: 100,
      damping: 15,
    },
  },
};

function PrivacyCard({ point, index }: { point: typeof privacyPoints[0]; index: number }) {
  const Icon = point.icon;
  const [coords, setCoords] = useState({ x: 0, y: 0 });
  const [isHovered, setIsHovered] = useState(false);

  const handleMouseMove = (e: React.MouseEvent<HTMLDivElement>) => {
    const rect = e.currentTarget.getBoundingClientRect();
    setCoords({
      x: e.clientX - rect.left,
      y: e.clientY - rect.top,
    });
  };

  return (
    <motion.div
      variants={itemVariants}
      onMouseMove={handleMouseMove}
      onMouseEnter={() => setIsHovered(true)}
      onMouseLeave={() => setIsHovered(false)}
      className="relative p-[1.5px] rounded-2xl overflow-hidden transition-all duration-500 cursor-default h-full"
      style={{
        background: isHovered
          ? `radial-gradient(200px circle at ${coords.x}px ${coords.y}px, rgba(254, 209, 4, 0.45), rgba(31, 31, 31, 0.4))`
          : "rgba(31, 31, 31, 0.4)",
        boxShadow: isHovered 
          ? "0 15px 30px -10px rgba(254, 209, 4, 0.08)"
          : "0 10px 40px rgba(0,0,0,0.5)",
      }}
    >
      <div
        className="relative z-10 bg-gradient-to-b from-[#0f0f11] to-[#070708] rounded-[15px] p-6 h-full flex flex-col justify-between overflow-hidden"
      >
        {/* Spotlight hover gradient overlay */}
        {isHovered && (
          <div 
            className="absolute inset-0 pointer-events-none transition-opacity duration-500" 
            style={{
              background: `radial-gradient(250px circle at ${coords.x}px ${coords.y}px, rgba(254, 209, 4, 0.04), transparent)`
            }}
          />
        )}
        
        <div>
          {/* Icon Container */}
          <div
            className="w-10 h-10 rounded-xl flex items-center justify-center mb-4 transition-all duration-500"
            style={{
              background: isHovered ? "rgba(254, 209, 4, 0.15)" : "rgba(254, 209, 4, 0.04)",
              border: isHovered ? "1px solid rgba(254, 209, 4, 0.3)" : "1px solid rgba(254, 209, 4, 0.1)",
              boxShadow: isHovered ? "0 0 15px rgba(254, 209, 4, 0.15)" : "none",
            }}
          >
            <Icon size={18} className="text-[#fed104] filter drop-shadow-[0_0_4px_rgba(254,209,4,0.2)]" />
          </div>

          {/* Card Title */}
          <h3
            className="text-white mb-2 font-bold tracking-tight text-[1rem] transition-colors duration-300"
            style={{
              fontFamily: "var(--font-display)",
              textShadow: isHovered ? "0 0 10px rgba(254, 209, 4, 0.1)" : "none",
            }}
          >
            {point.title}
          </h3>

          {/* Card Description */}
          <p
            className="text-zinc-400 leading-relaxed font-normal text-[0.825rem] transition-colors duration-300"
            style={{ fontFamily: "var(--font-body)" }}
          >
            {point.description}
          </p>
        </div>
      </div>
    </motion.div>
  );
}

export function Privacy() {
  const containerRef = useRef(null);
  const isInView = useInView(containerRef, { once: true, margin: "-100px" });

  const containerVariants = {
    hidden: {},
    visible: {
      transition: {
        staggerChildren: 0.06,
      },
    },
  };

  return (
    <section
      id="privacy"
      className="py-16 px-6 relative overflow-hidden"
      style={{ background: "linear-gradient(to bottom, #09090b, #030303)" }}
    >
      {/* Premium subtle grid pattern overlay */}
      <div 
        className="absolute inset-0 opacity-[0.03] pointer-events-none"
        style={{
          backgroundImage: `
            linear-gradient(to right, rgba(254, 209, 4, 0.15) 1px, transparent 1px),
            linear-gradient(to bottom, rgba(254, 209, 4, 0.15) 1px, transparent 1px)
          `,
          backgroundSize: "40px 40px",
        }}
      />

      {/* Decorative Golden Spotlights */}
      <div
        className="absolute left-[-10%] top-[20%] w-[600px] h-[600px] rounded-full opacity-[0.03] pointer-events-none select-none"
        style={{
          background: "radial-gradient(circle, #fed104 0%, transparent 70%)",
          filter: "blur(80px)",
        }}
      />
      <div
        className="absolute right-[-10%] bottom-[10%] w-[600px] h-[600px] rounded-full opacity-[0.025] pointer-events-none select-none"
        style={{
          background: "radial-gradient(circle, #fed104 0%, transparent 70%)",
          filter: "blur(100px)",
        }}
      />

      <div className="max-w-7xl mx-auto relative z-10">
        <div className="grid grid-cols-1 lg:grid-cols-12 gap-12 items-start">
          {/* Left Column (Span 5) */}
          <motion.div
            ref={containerRef}
            initial="hidden"
            animate={isInView ? "visible" : "hidden"}
            variants={containerVariants}
            className="lg:col-span-5 flex flex-col items-start lg:sticky lg:top-24"
          >
            {/* Premium Badge */}
            <motion.div 
              variants={itemVariants}
              className="inline-flex items-center gap-2 px-3 py-1.5 rounded-full border border-yellow-500/20 bg-yellow-500/5 text-[#fed104] text-xs uppercase tracking-[0.15em] mb-6 font-semibold backdrop-blur-sm shadow-sm"
            >
              <span className="w-1.5 h-1.5 rounded-full bg-[#fed104] animate-pulse" />
              Privacy & Security
            </motion.div>

            {/* Title */}
            <motion.h2
              variants={itemVariants}
              className="text-white mb-6 tracking-tight"
              style={{
                fontFamily: "var(--font-display)",
                fontWeight: 800,
                fontSize: "clamp(2.2rem, 5vw, 3.2rem)",
                lineHeight: 1.1,
              }}
            >
              Your data stays{" "}
              <span
                style={{
                  background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
                  WebkitBackgroundClip: "text",
                  WebkitTextFillColor: "transparent",
                  backgroundClip: "text",
                }}
              >
                yours. Always.
              </span>
            </motion.h2>

            {/* Description */}
            <motion.p
              variants={itemVariants}
              className="text-zinc-400 leading-relaxed mb-10 max-w-xl"
              style={{ fontFamily: "var(--font-body)", fontSize: "1.025rem" }}
            >
              MeetingFlow was designed from the ground up with privacy as a first-class citizen — 
              not an afterthought. Professional conversations are sensitive. We treat them that way.
            </motion.p>

            {/* Horizontal Dashboard-style Spacing Filler */}
            <motion.div
              variants={itemVariants}
              className="flex flex-col sm:flex-row items-center gap-6 w-full p-6 rounded-3xl bg-zinc-950/40 border border-zinc-900 backdrop-blur-md relative overflow-hidden"
              style={{
                boxShadow: "inset 0 1px 1px rgba(255,255,255,0.02)"
              }}
            >
              {/* Shield Graphic with Orbital Circles */}
              <div className="relative shrink-0 select-none">
                <div className="absolute inset-0 rounded-2xl bg-yellow-500/5 blur-md pointer-events-none" />
                <div className="absolute -inset-3 border border-dashed border-yellow-500/15 rounded-full animate-[spin_40s_linear_infinite]" />
                
                <div
                  className="w-20 h-20 rounded-2xl flex items-center justify-center relative overflow-hidden"
                  style={{
                    background: "linear-gradient(135deg, rgba(254,209,4,0.1) 0%, rgba(254,209,4,0.02) 100%)",
                    border: "1px solid rgba(254,209,4,0.18)",
                  }}
                >
                  <ShieldCheck size={36} className="text-[#fed104] filter drop-shadow-[0_0_8px_rgba(254,209,4,0.2)] animate-pulse" />
                </div>
                
                {/* Embedded Lock Badging */}
                <div
                  className="absolute -top-1.5 -right-1.5 w-6.5 h-6.5 rounded-full flex items-center justify-center"
                  style={{ 
                    background: "linear-gradient(135deg, rgba(254,209,4,0.25), rgba(254,209,4,0.05))", 
                    border: "1px solid rgba(254,209,4,0.3)"
                  }}
                >
                  <Lock size={10} className="text-[#fed104]" />
                </div>
              </div>

              {/* Status Info Dashboard & Badges */}
              <div className="flex-1 w-full flex flex-col gap-3">
                <div>
                  <div className="flex items-center gap-1.5 mb-1">
                    <span className="w-2 h-2 rounded-full bg-emerald-500 animate-ping" />
                    <span className="text-[10px] uppercase font-bold tracking-wider text-emerald-400">Zero-Trust Active</span>
                  </div>
                  <p className="text-[11px] text-zinc-500 leading-relaxed font-normal">
                    Audio is processed in memory and encrypted instantly. No trace left in plaintext.
                  </p>
                </div>

                {/* Compliance Tags */}
                <div className="flex flex-wrap gap-1.5">
                  {["GDPR", "CCPA", "SOC 2 Type II", "AES-256"].map((badge) => (
                    <span
                      key={badge}
                      className="text-[9px] px-2 py-0.5 rounded-md border border-yellow-500/15 text-[#fed104] bg-yellow-500/5 font-semibold"
                    >
                      {badge}
                    </span>
                  ))}
                </div>
              </div>
            </motion.div>
          </motion.div>

          {/* Right Column (Span 7 - 2-Column Cards Grid) */}
          <motion.div 
            initial="hidden"
            animate={isInView ? "visible" : "hidden"}
            variants={containerVariants}
            className="lg:col-span-7 grid grid-cols-1 sm:grid-cols-2 gap-5"
          >
            {privacyPoints.map((point, index) => (
              <PrivacyCard key={point.title} point={point} index={index} />
            ))}
          </motion.div>
        </div>
      </div>
    </section>
  );
}