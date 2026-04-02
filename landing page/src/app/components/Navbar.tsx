import { useState, useEffect } from "react";
import { motion, AnimatePresence } from "motion/react";
import { Menu, X, Zap } from "lucide-react";

export function Navbar() {
  const [scrolled, setScrolled] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 20);
    window.addEventListener("scroll", onScroll);
    return () => window.removeEventListener("scroll", onScroll);
  }, []);

  const links = ["Features", "How It Works", "Use Cases", "Pricing", "Privacy"];

  return (
    <motion.nav
      initial={{ y: -80, opacity: 0 }}
      animate={{ y: 0, opacity: 1 }}
      transition={{ duration: 0.6, ease: "easeOut" }}
      className={`fixed top-0 left-0 right-0 z-50 transition-all duration-300 ${
        scrolled
          ? "bg-[#0a0a0a]/90 backdrop-blur-xl border-b border-[#f5a40d]/10"
          : "bg-transparent"
      }`}
    >
      <div className="max-w-7xl mx-auto px-6 py-4 flex items-center justify-between">
        {/* Logo */}
        <div className="flex items-center gap-2.5">
          <div className="w-8 h-8 rounded-lg bg-gradient-to-br from-[#f5a40d] to-[#f5a40d] flex items-center justify-center shadow-lg shadow-[#f5a40d]/30">
            <Zap size={16} className="text-black fill-black" />
          </div>
          <span
            className="text-white"
            style={{ fontWeight: 700, fontSize: 'var(--title-large)' }}
          >
            Meeting<span className="text-[#f5a40d]">Flow</span>
          </span>
        </div>

        {/* Desktop Links */}
        <div className="hidden md:flex items-center gap-8">
          {links.map((link) => (
            <a
              key={link}
              href={`#${link.toLowerCase().replace(/ /g, "-")}`}
              className="text-[#9ca3af] hover:text-[#f5a40d] transition-colors duration-200"
              style={{ fontSize: 'var(--body-medium)', fontWeight: 500 }}
            >
              {link}
            </a>
          ))}
        </div>

        {/* CTA */}
        <div className="hidden md:flex items-center gap-3">
          <button
            className="text-[#9ca3af] hover:text-white transition-colors px-4 py-2"
            style={{ fontSize: 'var(--body-medium)', fontWeight: 500 }}
          >
            Sign In
          </button>
          <button
            className="px-5 py-2.5 rounded-lg bg-gradient-to-r from-[#f5a40d] to-[#f5a40d] text-black hover:opacity-90 transition-opacity shadow-lg shadow-[#f5a40d]/20"
            style={{ fontSize: 'var(--body-medium)', fontWeight: 600 }}
          >
            Download Free
          </button>
        </div>

        {/* Mobile toggle */}
        <button
          className="md:hidden text-white"
          onClick={() => setMobileOpen(!mobileOpen)}
        >
          {mobileOpen ? <X size={22} /> : <Menu size={22} />}
        </button>
      </div>

      {/* Mobile Menu */}
      <AnimatePresence>
        {mobileOpen && (
          <motion.div
            initial={{ opacity: 0, height: 0 }}
            animate={{ opacity: 1, height: "auto" }}
            exit={{ opacity: 0, height: 0 }}
            className="md:hidden bg-[#0f0f0f] border-t border-[#1f1f1f] overflow-hidden"
          >
            <div className="px-6 py-4 flex flex-col gap-4">
              {links.map((link) => (
                <a
                  key={link}
                  href={`#${link.toLowerCase().replace(/ /g, "-")}`}
                  className="text-[#9ca3af] hover:text-[#f5a40d] transition-colors py-1"
                  onClick={() => setMobileOpen(false)}
                  style={{ fontSize: 'var(--body-medium)', fontWeight: 500 }}
                >
                  {link}
                </a>
              ))}
              <button
                className="px-5 py-3 rounded-lg bg-gradient-to-r from-[#f5a40d] to-[#f5a40d] text-black mt-2"
                style={{ fontSize: 'var(--body-medium)', fontWeight: 600 }}
              >
                Download Free
              </button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </motion.nav>
  );
}