import { motion, useInView } from "framer-motion";
import { useEffect, useRef } from "react";
import Image from "next/image";
import gsap from "gsap";
import { Star } from "lucide-react";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

const testimonials = [
  {
    name: "Sarah Chen",
    role: "Senior Product Manager at Google",
    avatar: "https://images.unsplash.com/photo-1649589244330-09ca58e4fa64?w=80&h=80&fit=crop",
    quote:
      "MeetingFlow completely changed how I handle executive presentations. When the CTO threw a curveball question, the AI response appeared before I could panic. I landed the promotion.",
    stars: 5,
  },
  {
    name: "Marcus Rivera",
    role: "Founding Partner, Apex Ventures",
    avatar: "https://images.unsplash.com/photo-1554765345-6ad6a5417cde?w=80&h=80&fit=crop",
    quote:
      "We used this in three board sessions this quarter. The responses are eerily on-point — like having a brilliant advisor whispering in your ear. Our LPs noticed the difference. It's truly a secret weapon for any high-stakes meeting.",
    stars: 5,
  },
  {
    name: "Priya Sharma",
    role: "Enterprise Sales Director",
    avatar: "https://images.unsplash.com/photo-1678542230173-8e2c3eb87c85?w=80&h=80&fit=crop",
    quote:
      "Closed a $2.4M deal last month. The objection handling suggestions mid-call were spot-on. I stopped dreading competitive questions — I now welcome them. Every sales professional needs this installed yesterday.",
    stars: 5,
  },
  {
    name: "James Okafor",
    role: "Software Engineer (landed FAANG offer)",
    avatar: "https://images.unsplash.com/photo-1656313815939-6373a497bbf2?w=80&h=80&fit=crop",
    quote:
      "Used it across 12 technical interviews over 6 weeks. The system design suggestions were structured perfectly. Google, Meta, and Amazon all came back with offers. I've never felt so confident navigating complex system trade-offs.",
    stars: 5,
  },
  {
    name: "Emma Larsson",
    role: "Management Consultant, McKinsey",
    avatar: "https://images.unsplash.com/photo-1438761681033-6461ffad8d80?w=80&h=80&fit=crop",
    quote:
      "Client sessions are unpredictable. MeetingFlow keeps me anchored with precise, context-rich responses while I focus on reading the room. Indispensable tool.",
    stars: 5,
  },
  {
    name: "Daniel Kim",
    role: "Co-founder & CEO, TechScale",
    avatar: "https://images.unsplash.com/photo-1472099645785-5658abf4ff4e?w=80&h=80&fit=crop",
    quote:
      "Our seed pitch felt like we had a co-founder doing real-time research. Investors complimented our command of the details. We closed $3.2M that week.",
    stars: 5,
  },
];

export function Testimonials() {
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });
  const marqueeRef = useRef<HTMLDivElement>(null);
  const reducedMotion = useReducedMotion();

  // GSAP marquee animation
  useEffect(() => {
    if (!marqueeRef.current || reducedMotion) return;

    const container = marqueeRef.current;
    const scrollWidth = container.scrollWidth / 2;

    const tween = gsap.to(container, {
      x: -scrollWidth,
      duration: 40,
      ease: "none",
      repeat: -1,
    });

    // Pause on hover
    const handleMouseEnter = () => tween.pause();
    const handleMouseLeave = () => tween.resume();

    container.addEventListener("mouseenter", handleMouseEnter);
    container.addEventListener("mouseleave", handleMouseLeave);

    return () => {
      tween.kill();
      container.removeEventListener("mouseenter", handleMouseEnter);
      container.removeEventListener("mouseleave", handleMouseLeave);
    };
  }, [reducedMotion]);

  return (
    <section className="pt-20 pb-12 bg-[#0a0a0a] overflow-hidden">
      {/* Title stays centered */}
      <div className="max-w-7xl mx-auto px-6">
        <motion.div
          ref={titleRef}
          initial={{ opacity: 0, y: 30 }}
          animate={titleInView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.6 }}
          className="text-center mb-16"
        >
          <div className="mb-4 flex justify-center">
            <SectionBadge>Success Stories</SectionBadge>
          </div>
          <h2
            className="text-white leading-tight"
            style={{
              fontFamily: "var(--font-display)",
              fontWeight: 800,
              fontSize: "clamp(2rem, 4vw, 3rem)",
            }}
          >
            Professionals who
            <br />
            <span
              style={{
                background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              transformed their outcomes
            </span>
          </h2>
        </motion.div>
      </div>

      {/* Full-width marquee */}
      <div className="hidden md:block relative overflow-hidden">
        {/* Soft edge fades matching background */}
        <div className="absolute left-0 top-0 bottom-0 w-6 bg-gradient-to-r from-[#0a0a0a] to-transparent z-10 pointer-events-none" />
        <div className="absolute right-0 top-0 bottom-0 w-6 bg-gradient-to-l from-[#0a0a0a] to-transparent z-10 pointer-events-none" />
        
        <div 
          ref={marqueeRef}
          className="flex gap-5 will-change-transform py-2 px-6"
          style={{ width: "fit-content" }}
        >
            {/* Double the testimonials for seamless loop */}
            {[...testimonials, ...testimonials].map((t, i) => (
              <div
                key={`${t.name}-${i}`}
                className="w-[380px] flex-shrink-0 bg-[#0f0f0f] border border-[#1a1a1a] rounded-2xl p-7 hover:border-[#fed104]/30 hover:shadow-[0_0_30px_rgba(254,209,4,0.05)] transition-all duration-300 group"
              >
                {/* Stars */}
                <div className="flex gap-1 mb-5">
                  {Array.from({ length: t.stars }).map((_, j) => (
                    <Star key={j} size={14} className="fill-[#fed104] text-[#fed104]" />
                  ))}
                </div>

                <p
                  className="text-[#9ca3af] mb-8 leading-relaxed"
                  style={{ fontFamily: "var(--font-body)", fontSize: "0.95rem" }}
                >
                  "{t.quote}"
                </p>

                <div className="flex items-center gap-4">
                  <div className="relative w-12 h-12 rounded-full overflow-hidden border-2 border-[#1f1f1f] group-hover:border-[#fed104]/50 transition-colors">
                    <Image
                      src={t.avatar}
                      alt={t.name}
                      fill
                      sizes="48px"
                      className="object-cover"
                      loading="lazy"
                    />
                  </div>
                  <div>
                    <div
                      className="text-white"
                      style={{ fontFamily: "var(--font-display)", fontWeight: 700, fontSize: "1rem" }}
                    >
                      {t.name}
                    </div>
                    <div
                      className="text-[#6b7280]"
                      style={{ fontFamily: "var(--font-body)", fontSize: "0.8rem", fontWeight: 500 }}
                    >
                      {t.role}
                    </div>
                  </div>
                </div>
              </div>
            ))}
          </div>
        </div>
        
        {/* Mobile fallback - stays centered */}
        <div className="flex flex-col gap-5 md:hidden px-6">
          {testimonials.map((t, i) => (
            <motion.div
              key={t.name}
              initial={{ opacity: 0, y: 40 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true }}
              transition={{ duration: 0.55 }}
              className="bg-[#0f0f0f] border border-[#1a1a1a] rounded-2xl p-6"
            >
              {/* Stars */}
              <div className="flex gap-1 mb-4">
                {Array.from({ length: t.stars }).map((_, j) => (
                  <Star key={j} size={14} className="fill-[#fed104] text-[#fed104]" />
                ))}
              </div>

              <p
                className="text-[#9ca3af] mb-6 leading-relaxed"
                style={{ fontFamily: "var(--font-body)", fontSize: "0.95rem" }}
              >
                "{t.quote}"
              </p>

              <div className="flex items-center gap-4">
                <div className="relative w-12 h-12 rounded-full overflow-hidden border border-[#252525]">
                  <Image
                    src={t.avatar}
                    alt={t.name}
                    fill
                    sizes="48px"
                    className="object-cover"
                    loading="lazy"
                  />
                </div>
                <div>
                  <div
                    className="text-white"
                    style={{ fontFamily: "var(--font-display)", fontWeight: 700, fontSize: "1rem" }}
                  >
                    {t.name}
                  </div>
                  <div
                    className="text-[#6b7280]"
                    style={{ fontFamily: "var(--font-body)", fontSize: "0.8rem" }}
                  >
                    {t.role}
                  </div>
                </div>
              </div>
            </motion.div>
          ))}
        </div>
    </section>
  );
}
