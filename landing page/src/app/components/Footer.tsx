import { Zap, Twitter, Github, Linkedin } from "lucide-react";

const footerLinks = {
  Product: ["Features", "How It Works", "Pricing", "Changelog", "Roadmap"],
  Company: ["About", "Blog", "Careers", "Press Kit"],
  Support: ["Documentation", "Help Center", "Privacy Policy", "Terms of Service"],
  "Use Cases": ["Job Interviews", "Investor Pitches", "Sales Calls", "Board Presentations"],
};

export function Footer() {
  return (
    <footer className="bg-[#080808] border-t border-[#141414] py-16 px-6">
      <div className="max-w-7xl mx-auto">
        <div className="grid grid-cols-2 md:grid-cols-5 gap-10 mb-14">
          {/* Brand */}
          <div className="col-span-2 md:col-span-1">
            <div className="flex items-center gap-2.5 mb-4">
              <div className="w-8 h-8 rounded-lg bg-gradient-to-br from-[#f5a40d] to-[#f5a40d] flex items-center justify-center">
                <Zap size={15} className="text-black fill-black" />
              </div>
              <span
                className="text-white"
                style={{ fontFamily: "var(--font-display)", fontWeight: 700, fontSize: "1.1rem" }}
              >
                Meeting<span className="text-[#f5a40d]">Flow</span>
              </span>
            </div>
            <p
              className="text-[#6b7280] leading-relaxed mb-6"
              style={{ fontSize: 'var(--body-small)' }}
            >
              Real-time AI meeting assistant for macOS. Win every meeting, interview, and presentation.
            </p>
            <div className="flex items-center gap-3">
              {[Twitter, Github, Linkedin].map((Icon, i) => (
                <button
                  key={i}
                  className="w-9 h-9 rounded-lg border border-[#1f1f1f] flex items-center justify-center text-[#6b7280] hover:text-[#f5a40d] hover:border-[#f5a40d]/30 transition-colors"
                >
                  <Icon size={15} />
                </button>
              ))}
            </div>
          </div>

          {/* Links */}
          {Object.entries(footerLinks).map(([category, links]) => (
            <div key={category}>
              <h5
                className="text-white mb-4"
                style={{
                  fontFamily: "var(--font-display)",
                  fontWeight: 600,
                  fontSize: "0.875rem",
                }}
              >
                {category}
              </h5>
              <ul className="space-y-3">
                {links.map((link) => (
                  <li key={link}>
                    <a
                      href="#"
                      className="text-[#6b7280] hover:text-[#f5a40d] transition-colors"
                      style={{ fontSize: 'var(--body-small)' }}
                    >
                      {link}
                    </a>
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>

        {/* Bottom bar */}
        <div className="border-t border-[#141414] pt-8 flex flex-col sm:flex-row items-center justify-between gap-4">
          <p
            className="text-[#6b7280]"
            style={{ fontSize: 'var(--body-small)' }}
          >
            © 2025 MeetingFlow, Inc. All rights reserved.
          </p>
          <div className="flex items-center gap-2">
            <div className="w-2 h-2 rounded-full bg-[#22c55e] animate-pulse" />
            <span
              className="text-[#6b7280]"
              style={{ fontSize: 'var(--body-small)' }}
            >
              All systems operational
            </span>
          </div>
        </div>
      </div>
    </footer>
  );
}