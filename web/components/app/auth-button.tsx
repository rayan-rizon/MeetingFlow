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
        className="rounded-full bg-white px-5 py-2 text-sm font-bold text-slate-950 transition-all hover:scale-105 active:scale-95 shadow-lg shadow-white/5"
      >
        Sign in
      </Link>
    );
  }

  return (
    <div className="flex items-center gap-3">
       <Link href="/dashboard/profile" className="hidden sm:flex h-9 w-9 items-center justify-center rounded-full bg-white/5 border border-white/10 text-slate-400 hover:text-white hover:bg-white/10 transition-all">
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
        className="flex items-center gap-2 rounded-full border border-white/5 bg-white/[0.04] px-4 py-2 text-sm font-bold text-slate-300 transition-all hover:bg-white/10 hover:text-white active:scale-95"
      >
        <LogOut className="h-4 w-4" />
        <span className="hidden xs:inline">Sign out</span>
      </button>
    </div>
  );
}
