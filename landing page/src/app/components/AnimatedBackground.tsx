import { motion } from "framer-motion";

export function AnimatedBackground() {
  return (
    <div className="absolute inset-0 overflow-hidden pointer-events-none">
      {/* Floating orbs */}
      <motion.div
        animate={{
          x: [0, 100, 0],
          y: [0, -50, 0],
        }}
        transition={{
          duration: 20,
          repeat: Infinity,
          ease: "easeInOut",
        }}
        className="absolute top-20 left-[10%] w-64 h-64 rounded-full opacity-10 blur-[80px]"
        style={{
          background: "radial-gradient(circle, #f5a40d 0%, transparent 70%)",
        }}
      />
      
      <motion.div
        animate={{
          x: [0, -80, 0],
          y: [0, 60, 0],
        }}
        transition={{
          duration: 25,
          repeat: Infinity,
          ease: "easeInOut",
          delay: 2,
        }}
        className="absolute top-[40%] right-[15%] w-72 h-72 rounded-full opacity-10 blur-[100px]"
        style={{
          background: "radial-gradient(circle, #fac842 0%, transparent 70%)",
        }}
      />

      <motion.div
        animate={{
          x: [0, 60, 0],
          y: [0, -80, 0],
        }}
        transition={{
          duration: 22,
          repeat: Infinity,
          ease: "easeInOut",
          delay: 4,
        }}
        className="absolute bottom-[20%] left-[20%] w-80 h-80 rounded-full opacity-10 blur-[90px]"
        style={{
          background: "radial-gradient(circle, #f5a40d 0%, transparent 70%)",
        }}
      />

      {/* Animated grid */}
      <div
        className="absolute inset-0 opacity-[0.03]"
        style={{
          backgroundImage: `
            linear-gradient(rgba(245,164,13,0.3) 1px, transparent 1px),
            linear-gradient(90deg, rgba(245,164,13,0.3) 1px, transparent 1px)
          `,
          backgroundSize: "50px 50px",
        }}
      />
    </div>
  );
}
