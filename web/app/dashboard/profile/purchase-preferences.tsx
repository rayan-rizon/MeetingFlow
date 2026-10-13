"use client";
import { useState } from "react";
import { Button, Deck, DeckHeader, Notice } from "@/components/console/kit";
import { createClient } from "@/lib/supabase/client";

function cookie(name: string) {
  const value = document.cookie.split("; ").find(part => part.startsWith(name + "="))?.slice(name.length + 1);
  try { return value ? decodeURIComponent(value) : null; } catch { return null; }
}

export function PurchasePreferences({ initialAnalytics, initialMarketing }: { initialAnalytics: boolean; initialMarketing: boolean }) {
  const [analytics, setAnalytics] = useState(initialAnalytics);
  const [marketing, setMarketing] = useState(initialMarketing);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState<{ tone: "ok" | "danger"; text: string } | null>(null);
  async function save() {
    setSaving(true); setNotice(null);
    try {
      const gaCookie = cookie("_ga")?.match(/^GA\d+\.\d+\.(\d+\.\d+)$/)?.[1];
      const existing = await createClient().from("purchase_tracking_preferences").select("ga_client_id,fbp,fbc").maybeSingle();
      if (existing.error) throw new Error("Preferences unavailable");
      const ga = gaCookie ?? existing.data?.ga_client_id ?? `${crypto.getRandomValues(new Uint32Array(1))[0]}.${Math.floor(Date.now()/1000)}`;
      const fbp = cookie("_fbp") ?? existing.data?.fbp;
      const fbc = cookie("_fbc") ?? existing.data?.fbc;
      if (marketing && !fbp) {
        setNotice({ tone: "danger", text: "To enable ad measurement, first allow Marketing cookies on the public website, then return here to save." });
        return;
      }
      const { error } = await createClient().rpc("set_purchase_tracking_preferences", {
        p_analytics: analytics, p_marketing: marketing,
        p_ga_client_id: analytics ? ga : null, p_ga_session_id: null,
        p_fbp: marketing ? fbp : null, p_fbc: marketing ? fbc ?? null : null,
      });
      if (error) throw new Error("Save failed");
      setNotice({ tone: "ok", text: "Purchase measurement preferences saved." });
    } catch {
      setNotice({ tone: "danger", text: "Could not save preferences. Please try again." });
    } finally { setSaving(false); }
  }
  return <Deck>
    <DeckHeader title="Optional purchase measurement" note="Help us understand which visits lead to purchases. These choices apply to future purchases from the desktop app and website, including renewals." />
    <div className="space-y-4 p-5 text-sm text-ink-muted">
      <label className="flex items-start gap-3"><input type="checkbox" checked={analytics} onChange={e=>setAnalytics(e.target.checked)} className="mt-1" /><span>Share purchase amount, currency, product, and transaction ID with Google Analytics, using a browser identifier.</span></label>
      <label className="flex items-start gap-3"><input type="checkbox" checked={marketing} onChange={e=>setMarketing(e.target.checked)} className="mt-1" /><span>Share the same purchase details and Meta browser identifiers with Meta to measure advertising performance.</span></label>
      <p>No email, name, card details, meeting audio, or transcripts are shared. You can withdraw either choice here. Our own billing records remain necessary to provide your purchases.</p>
      {notice ? <Notice status={notice.tone === "ok" ? "success" : "error"}>{notice.text}</Notice> : null}
      <Button onClick={save} disabled={saving}>{saving ? "Saving…" : "Save measurement preferences"}</Button>
    </div>
  </Deck>;
}
