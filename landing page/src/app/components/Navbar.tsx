import { useState, useEffect } from "react";
import { motion, AnimatePresence } from "framer-motion";
import { Menu, X } from "lucide-react";
import { BrandLogo } from "./BrandLogo";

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
          ? "glass border-b border-[#fed104]/10"
          : "bg-gradient-to-b from-black/85 via-black/40 to-transparent"
      }`}
    >
      <div className="max-w-7xl mx-auto px-6 py-4 flex items-center justify-between">
        <BrandLogo />

        {/* Desktop Links */}
        <div className="hidden md:flex items-center gap-8">
          {links.map((link) => (
            <a
              key={link}
              href={`#${link.toLowerCase().replace(/ /g, "-")}`}
              className="text-[#d1d5db] hover:text-[#fed104] transition-colors duration-200"
              style={{ fontSize: 'var(--body-medium)', fontWeight: 600 }}
            >
              {link}
            </a>
          ))}
        </div>

        {/* CTA */}
        <div className="hidden md:flex items-center gap-3">
          <button
            className="text-[#d1d5db] hover:text-white transition-colors px-4 py-2"
            style={{ fontSize: 'var(--body-medium)', fontWeight: 600 }}
          >
            Sign In
          </button>
          <button
            className="px-5 py-2.5 rounded-lg bg-gradient-to-r from-[#fed104] to-[#c69400] text-black hover:opacity-90 transition-opacity shadow-lg shadow-[#fed104]/20"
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
                  className="text-[#d1d5db] hover:text-[#fed104] transition-colors py-1"
                  onClick={() => setMobileOpen(false)}
                  style={{ fontSize: 'var(--body-medium)', fontWeight: 600 }}
                >
                  {link}
                </a>
              ))}
              <button
                className="px-5 py-3 rounded-lg bg-gradient-to-r from-[#fed104] to-[#c69400] text-black mt-2"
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
