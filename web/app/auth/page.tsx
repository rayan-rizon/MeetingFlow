import { redirect } from "next/navigation";
import { normalizeNextPath } from "@/lib/safe-next";

type LegacyAuthSearchParams = Record<string, string | string[] | undefined>;

export default async function LegacyAuthPage({
  searchParams
}: {
  searchParams: Promise<LegacyAuthSearchParams>;
}) {
  const params = await searchParams;
  const nextParams = new URLSearchParams();

  const nextValue = params.next;
  const planValue = params.plan;
  if (typeof nextValue === "string") {
    nextParams.set("next", normalizeNextPath(nextValue));
  }
  if (typeof planValue === "string") {
    nextParams.set("plan", planValue);
  }

  const query = nextParams.toString();
  redirect(query ? `/sign-in?${query}` : "/sign-in");
}
