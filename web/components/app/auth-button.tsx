"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";
import { CircleUserRound, LogOut } from "lucide-react";

export function AuthButton({
  isAuthenticated
}: {
  isAuthenticated: boolean;
}) {
  const router = useRouter();

  if (!isAuthenticated) {
    return (
      <Link
        href="/sign-in"
        className="inline-flex h-11 items-center rounded-full border border-white/10 bg-white/[0.07] px-5 text-sm font-black text-white shadow-lg shadow-black/20 transition-all hover:border-[#fed104]/35 hover:bg-white/[0.12] hover:text-[#fed104] active:scale-95"
      >
        Sign in
      </Link>
    );
  }

  return (
    <div className="flex items-center gap-3">
       <Link href="/dashboard/profile" className="hidden h-11 w-11 items-center justify-center rounded-full border border-white/10 bg-white/[0.06] text-slate-300 transition-all hover:border-[#fed104]/35 hover:bg-white/[0.1] hover:text-[#fed104] sm:flex">
         <CircleUserRound className="h-4 w-4" />
       </Link>
       <button
        type="button"
        onClick={async () => {
          const supabase = createClient();
          await supabase.auth.signOut();
          router.push("/");
          router.refresh();
        }}
        className="flex h-11 items-center gap-2 rounded-full border border-white/10 bg-white/[0.06] px-4 text-sm font-black text-slate-200 transition-all hover:border-[#fed104]/35 hover:bg-white/[0.1] hover:text-[#fed104] active:scale-95"
      >
        <LogOut className="h-4 w-4" />
        <span className="hidden xs:inline">Sign out</span>
      </button>
    </div>
  );
}
