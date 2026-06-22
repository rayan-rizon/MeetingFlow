import { motion } from "framer-motion";

export function AIProcessingNode() {
  return (
    <div className="relative w-10 h-10 flex items-center justify-center">
      {/* Central Node */}
      <motion.div
        className="w-4 h-4 rounded-full bg-[#fed104] shadow-[0_0_20px_#fed104]"
        animate={{
          scale: [1, 1.2, 1],
          opacity: [0.8, 1, 0.8],
        }}
        transition={{
          duration: 2,
          repeat: Infinity,
          ease: "easeInOut",
        }}
      />
      
      {/* Rotating Rings */}
      {[0, 1].map((i) => (
        <motion.div
          key={i}
          className="absolute border border-[#fed104]/20 rounded-full"
          style={{
            width: 25 + i * 15,
            height: 25 + i * 15,
          }}
          animate={{
            rotate: i % 2 === 0 ? 360 : -360,
            scale: [1, 1.05, 1],
          }}
          transition={{
            rotate: {
              duration: 4 + i * 2,
              repeat: Infinity,
              ease: "linear",
            },
            scale: {
              duration: 3,
              repeat: Infinity,
              ease: "easeInOut",
            }
          }}
        >
          {/* Accent dot on the ring */}
          <div 
            className="absolute -top-1 left-1/2 -translate-x-1/2 w-1.5 h-1.5 rounded-full bg-[#fed104]" 
            style={{ boxShadow: "0 0 8px #fed104" }}
          />
        </motion.div>
      ))}

      {/* Pulsing Aura */}
      <motion.div
        className="absolute w-full h-full rounded-full border border-[#fed104]/10"
        initial={{ scale: 0.8, opacity: 0 }}
        animate={{ scale: 2, opacity: [0, 0.3, 0] }}
        transition={{
          duration: 3,
          repeat: Infinity,
          ease: "easeOut",
        }}
      />
    </div>
  );
}

export function NeuralGlow() {
  return (
    <svg width="40" height="40" viewBox="0 0 40 40">
      <defs>
        <radialGradient id="nodeGlow" cx="50%" cy="50%" r="50%">
          <stop offset="0%" stopColor="#fed104" stopOpacity="1" />
          <stop offset="100%" stopColor="#fed104" stopOpacity="0" />
        </radialGradient>
      </defs>
      
      {/* Central Star */}
      <motion.path
        d="M20 5 L23 15 L35 15 L25 22 L28 35 L20 28 L12 35 L15 22 L5 15 L17 15 Z"
        fill="#fed104"
        animate={{
          scale: [0.8, 1, 0.8],
          rotate: [0, 10, 0],
          filter: [
            "drop-shadow(0 0 2px #fed104)",
            "drop-shadow(0 0 8px #fed104)",
            "drop-shadow(0 0 2px #fed104)",
          ],
        }}
        transition={{
          duration: 3,
          repeat: Infinity,
          ease: "easeInOut",
        }}
      />

      {/* Orbiting particles */}
      {[0, 120, 240].map((angle, i) => (
        <motion.circle
          key={i}
          r="1.5"
          fill="#fed104"
          animate={{
            cx: [
              20 + 15 * Math.cos((angle * Math.PI) / 180),
              20 + 15 * Math.cos(((angle + 360) * Math.PI) / 180)
            ],
            cy: [
              20 + 15 * Math.sin((angle * Math.PI) / 180),
              20 + 15 * Math.sin(((angle + 360) * Math.PI) / 180)
            ],
            opacity: [0.3, 1, 0.3],
          }}
          transition={{
            cx: { duration: 5, repeat: Infinity, ease: "linear" },
            cy: { duration: 5, repeat: Infinity, ease: "linear" },
          }}
        />
      ))}
    </svg>
  );
}
