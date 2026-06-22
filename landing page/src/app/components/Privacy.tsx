import { motion, useInView } from "framer-motion";
import { useRef } from "react";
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

export function Privacy() {
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });

  return (
    <section
      id="privacy"
      className="py-28 px-6 relative overflow-hidden"
      style={{ background: "linear-gradient(to bottom, #0a0a0a, #0d0d0d)" }}
    >
      {/* Background decoration */}
      <div
        className="absolute right-0 top-1/2 -translate-y-1/2 w-[500px] h-[500px] rounded-full opacity-5 pointer-events-none"
        style={{
          background: "radial-gradient(circle, #fed104, transparent 70%)",
        }}
      />

      <div className="max-w-7xl mx-auto relative z-10">
        <div className="grid grid-cols-1 lg:grid-cols-2 gap-16 items-center">
          {/* Left */}
          <motion.div
            ref={titleRef}
            initial={{ opacity: 0, x: -40 }}
            animate={titleInView ? { opacity: 1, x: 0 } : {}}
            transition={{ duration: 0.7 }}
          >
            <span
              className="text-[#fed104] text-sm uppercase tracking-[0.2em] block mb-4"
              style={{ fontFamily: "var(--font-body)", fontWeight: 600 }}
            >
              Privacy & Security
            </span>
            <h2
              className="text-white mb-6"
              style={{
                fontFamily: "var(--font-display)",
                fontWeight: 800,
                fontSize: "clamp(2rem, 4vw, 2.8rem)",
                lineHeight: 1.15,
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
            </h2>
            <p
              className="text-[#6b7280] leading-relaxed mb-8"
              style={{ fontFamily: "var(--font-body)", fontSize: "1rem" }}
            >
              MeetingFlow was designed from the ground up with privacy as a first-class citizen — 
              not an afterthought. Professional conversations are sensitive. We treat them that way.
            </p>

            {/* Shield visual */}
            <div className="relative inline-block">
              <div
                className="w-28 h-28 rounded-2xl flex items-center justify-center"
                style={{
                  background: "linear-gradient(135deg, rgba(254,209,4,0.12), rgba(254,209,4,0.04))",
                  border: "1px solid rgba(254,209,4,0.2)",
                }}
              >
                <ShieldCheck size={52} className="text-[#fed104]" />
              </div>
              <div
                className="absolute -top-2 -right-2 w-8 h-8 rounded-full flex items-center justify-center"
                style={{ background: "rgba(254,209,4,0.15)", border: "1px solid rgba(254,209,4,0.3)" }}
              >
                <Lock size={14} className="text-[#fed104]" />
              </div>
              <div
                className="absolute -bottom-2 -left-2 w-6 h-6 rounded-full"
                style={{ background: "rgba(254,209,4,0.3)" }}
              />
            </div>

            <div className="mt-8 flex flex-wrap gap-2">
              {["GDPR", "CCPA", "SOC 2 Type II", "AES-256"].map((badge) => (
                <span
                  key={badge}
                  className="text-xs px-3 py-1.5 rounded-full border border-[#fed104]/20 text-[#fed104] bg-[#fed104]/5"
                  style={{ fontFamily: "var(--font-body)", fontWeight: 500 }}
                >
                  {badge}
                </span>
              ))}
            </div>
          </motion.div>

          {/* Right - Grid */}
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
            {privacyPoints.map((point, i) => {
              const Icon = point.icon;
              return (
                <motion.div
                  key={point.title}
                  initial={{ opacity: 0, y: 30 }}
                  whileInView={{ opacity: 1, y: 0 }}
                  viewport={{ once: true }}
                  transition={{ duration: 0.5, delay: i * 0.08 }}
                  className="bg-[#0f0f0f] border border-[#1a1a1a] rounded-xl p-5 hover:border-[#fed104]/20 transition-colors group"
                >
                  <div
                    className="w-9 h-9 rounded-lg flex items-center justify-center mb-3"
                    style={{ background: "rgba(254,209,4,0.1)" }}
                  >
                    <Icon size={16} className="text-[#fed104]" />
                  </div>
                  <h4
                    className="text-white mb-1.5"
                    style={{
                      fontFamily: "var(--font-display)",
                      fontWeight: 600,
                      fontSize: "0.9rem",
                    }}
                  >
                    {point.title}
                  </h4>
                  <p
                    className="text-[#4b5563] leading-relaxed"
                    style={{ fontFamily: "var(--font-body)", fontSize: "0.8rem" }}
                  >
                    {point.description}
                  </p>
                </motion.div>
              );
            })}
          </div>
        </div>
      </div>
    </section>
  );
}