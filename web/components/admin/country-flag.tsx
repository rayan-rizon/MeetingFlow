import { Globe2 } from "lucide-react";
import { countryIdentity } from "@/lib/signup-acquisition";

/** Consistent, accessible country metadata across the admin panel. */
export function CountryFlag({ code }: { code: string | null }) {
  const country = countryIdentity(code);
  return country ? (
    <span className="shrink-0 text-[14px] leading-none" role="img"
      aria-label={country.name} title={country.name}>{country.flag}</span>
  ) : (
    <span className="inline-flex shrink-0" role="img" aria-label="Country not captured" title="Country not captured">
      <Globe2 aria-hidden="true" className="size-3.5 text-ink-faint" />
    </span>
  );
}
