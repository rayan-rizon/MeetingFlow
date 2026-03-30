"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { motion } from "framer-motion";
import { AuthButton } from "@/components/app/auth-button";
import { cn } from "@/lib/utils";

export function TopNav({
  isAuthenticated
}: {
  isAuthenticated: boolean;
}) {
  const pathname = usePathname();

  const navItems = [
    { name: "Pricing", href: "/pricing" },
    { name: "App", href: "/app" },
    { name: "Setup", href: "/app/setup" },
    { name: "Billing", href: "/app/billing" }
  ];

  return (
    <motion.header 
      initial={{ y: -20, opacity: 0 }}
      animate={{ y: 0, opacity: 1 }}
      className="sticky top-0 z-50 border-b border-white/5 bg-graphite/40 shadow-xl backdrop-blur-xl"
    >
      <div className="mx-auto flex max-w-7xl items-center justify-between px-6 py-4 md:px-10 lg:px-12">
        <Link 
          href="/" 
          className="group flex items-center gap-2 font-display text-2xl font-bold tracking-tight text-shell transition-transform active:scale-95"
        >
          <div className="flex h-8 w-8 items-center justify-center rounded-lg bg-gradient-to-br from-amber-400 to-amber-600 shadow-[0_0_15px_rgba(251,191,36,0.3)] group-hover:shadow-[0_0_20px_rgba(251,191,36,0.5)] transition-shadow">
            <span className="text-slate-950 font-black text-lg">M</span>
          </div>
          <span>Meeting Flow</span>
        </Link>

        <nav className="hidden items-center gap-1 text-sm md:flex">
          {navItems.map((item) => {
            const isActive = pathname === item.href;
            return (
              <Link 
                key={item.href}
                href={item.href} 
                className={cn(
                  "relative rounded-full px-4 py-2 transition-all duration-300",
                  isActive 
                    ? "text-amber-300 bg-white/5" 
                    : "text-slate-400 hover:text-white hover:bg-white/10"
                )}
              >
                {item.name}
              </Link>
            );
          })}
        </nav>

        <div className="flex items-center gap-4">
          <AuthButton isAuthenticated={isAuthenticated} />
        </div>
      </div>
    </motion.header>
  );
}
