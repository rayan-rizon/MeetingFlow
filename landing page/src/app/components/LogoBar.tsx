import { motion } from "framer-motion";

const companies = [
  "Google", "McKinsey", "Goldman Sachs", "Apple", "Microsoft", "OpenAI", "Meta", "Deloitte"
];

export function LogoBar() {
  return (
    <section className="bg-[#0d0d0d] border-y border-[#1a1a1a] py-10 overflow-hidden">
      <div className="max-w-7xl mx-auto px-6 mb-6 text-center">
        <p
          className="text-[#4b5563] text-sm uppercase tracking-[0.2em]"
          style={{ fontFamily: "'Inter', sans-serif", fontWeight: 500 }}
        >
          Used by professionals at
        </p>
      </div>
      <div className="relative">
        <div className="absolute left-0 top-0 bottom-0 w-24 z-10 pointer-events-none"
          style={{ background: "linear-gradient(to right, #0d0d0d, transparent)" }} />
        <div className="absolute right-0 top-0 bottom-0 w-24 z-10 pointer-events-none"
          style={{ background: "linear-gradient(to left, #0d0d0d, transparent)" }} />
        <motion.div
          className="flex gap-12 items-center"
          animate={{ x: ["0%", "-50%"] }}
          transition={{ duration: 20, repeat: Infinity, ease: "linear" }}
          style={{ width: "max-content" }}
        >
          {[...companies, ...companies].map((name, i) => (
            <div
              key={i}
              className="text-[#2e2e2e] whitespace-nowrap hover:text-[#f5a40d]/40 transition-colors"
              style={{
                fontFamily: "'Syne', sans-serif",
                fontWeight: 700,
                fontSize: "1.15rem",
                letterSpacing: "0.05em",
              }}
            >
              {name}
            </div>
          ))}
        </motion.div>
      </div>
    </section>
  );
}
