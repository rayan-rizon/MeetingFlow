import { motion } from "framer-motion";

export function VoiceWave() {
  return (
    <div className="flex items-center gap-1.5 h-6">
      {[...Array(6)].map((_, i) => (
        <motion.div
          key={i}
          className="w-1 rounded-full bg-[#f5a40d]"
          animate={{
            height: ["20%", "70%", "30%", "90%", "20%"],
            opacity: [0.3, 1, 0.5, 1, 0.3],
          }}
          transition={{
            duration: 1.5,
            repeat: Infinity,
            delay: i * 0.1,
            ease: "easeInOut",
          }}
          style={{
            boxShadow: "0 0 10px rgba(245,164,13,0.3)",
          }}
        />
      ))}
    </div>
  );
}

export function FluidWave() {
  return (
    <svg width="100%" height="40" viewBox="0 0 200 40" preserveAspectRatio="none">
      {[0, 1, 2].map((i) => (
        <motion.path
          key={i}
          fill="none"
          stroke="#f5a40d"
          strokeWidth="1.5"
          strokeOpacity={0.15 + (i * 0.1)}
          initial={{ d: "M0 20 Q 50 20 100 20 T 200 20" }}
          animate={{
            d: [
              `M0 20 Q 50 ${i % 2 === 0 ? 10 : 30} 100 20 T 200 20`,
              `M0 20 Q 50 ${i % 2 === 0 ? 30 : 10} 100 20 T 200 20`,
              `M0 20 Q 50 ${i % 2 === 0 ? 10 : 30} 100 20 T 200 20`,
            ]
          }}
          transition={{
            duration: 3 + i,
            repeat: Infinity,
            ease: "easeInOut",
          }}
        />
      ))}
    </svg>
  );
}
