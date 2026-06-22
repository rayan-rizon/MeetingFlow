import { motion } from "framer-motion";

export function MicAnim({ color = "#fed104" }: { color?: string }) {
  return (
    <svg width="40" height="40" viewBox="0 0 24 24" fill="none" stroke={color} strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <motion.path
        d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z"
        animate={{
          scale: [1, 1.05, 1],
          y: [0, -1, 0]
        }}
        transition={{ duration: 2, repeat: Infinity }}
      />
      <path d="M19 10v2a7 7 0 0 1-14 0v-2" />
      <line x1="12" y1="19" x2="12" y2="22" />
      <line x1="8" y1="22" x2="16" y2="22" />
      {/* Sound waves */}
      {[0, 1, 2].map((i) => (
        <motion.circle
          key={i}
          cx="12"
          cy="12"
          r="8"
          initial={{ opacity: 0, scale: 0.5 }}
          animate={{ opacity: [0, 0.4, 0], scale: [0.8, 1.5, 2] }}
          transition={{
            duration: 2,
            repeat: Infinity,
            delay: i * 0.6,
            ease: "easeOut",
          }}
          strokeWidth="1"
          stroke={color}
          style={{ pointerEvents: "none" }}
        />
      ))}
    </svg>
  );
}

export function FileAnim({ color = "#fed104" }: { color?: string }) {
  return (
    <svg width="40" height="40" viewBox="0 0 24 24" fill="none" stroke={color} strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M14.5 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7.5L14.5 2z" />
      <polyline points="14 2 14 8 20 8" />
      {/* Writing lines */}
      {[0, 1, 2].map((i) => (
        <motion.line
          key={i}
          x1="8"
          y1={13 + i * 4}
          x2="16"
          y2={13 + i * 4}
          initial={{ pathLength: 0 }}
          animate={{ pathLength: [0, 1, 1, 0], opacity: [0, 1, 1, 0] }}
          transition={{
            duration: 3,
            repeat: Infinity,
            delay: i * 0.5,
            times: [0, 0.3, 0.7, 1]
          }}
        />
      ))}
    </svg>
  );
}

export function CpuAnim({ color = "#fed104" }: { color?: string }) {
  return (
    <svg width="40" height="40" viewBox="0 0 24 24" fill="none" stroke={color} strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <rect x="4" y="4" width="16" height="16" rx="2" ry="2" />
      <rect x="9" y="9" width="6" height="6" />
      <motion.line x1="9" y1="1" x2="9" y2="4" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.1 }} />
      <motion.line x1="15" y1="1" x2="15" y2="4" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.2 }} />
      <motion.line x1="9" y1="20" x2="9" y2="23" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.3 }} />
      <motion.line x1="15" y1="20" x2="15" y2="23" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.4 }} />
      <motion.line x1="20" y1="9" x2="23" y2="9" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.5 }} />
      <motion.line x1="20" y1="15" x2="23" y2="15" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.6 }} />
      <motion.line x1="1" y1="9" x2="4" y2="9" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.7 }} />
      <motion.line x1="1" y1="15" x2="4" y2="15" animate={{ opacity: [0.3, 1, 0.3] }} transition={{ duration: 1, repeat: Infinity, delay: 0.8 }} />
      
      {/* Signal pulse */}
      <motion.rect
        x="9" y="9" width="6" height="6"
        fill={color}
        initial={{ opacity: 0, scale: 1 }}
        animate={{ opacity: [0, 0.3, 0], scale: [1, 1.5, 2] }}
        transition={{ duration: 2, repeat: Infinity }}
      />
    </svg>
  );
}

export function EyeAnim({ color = "#fed104" }: { color?: string }) {
  return (
    <svg width="40" height="40" viewBox="0 0 24 24" fill="none" stroke={color} strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z" />
      <motion.circle
        cx="12"
        cy="12"
        r="3"
        animate={{
          scale: [1, 1.2, 1],
          strokeWidth: [2, 3, 2]
        }}
        transition={{ duration: 3, repeat: Infinity }}
      />
      {/* Scanning effect */}
      <motion.line
        x1="12" y1="8" x2="12" y2="16"
        strokeWidth="1"
        initial={{ opacity: 0, scaleY: 0 }}
        animate={{ opacity: [0, 1, 0], scaleY: [0.5, 1.2, 0.5], x: [8, 16, 8] }}
        transition={{ duration: 4, repeat: Infinity, ease: "linear" }}
      />
    </svg>
  );
}
