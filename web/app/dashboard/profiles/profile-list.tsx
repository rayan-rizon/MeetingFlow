import Link from "next/link";
import Image from "next/image";
import { AlertCircle, Plus, RefreshCw } from "lucide-react";
import { Button, Deck } from "@/components/console/kit";
import type { SyncRecord } from "@/lib/basic-sync";
import { ProfileCardMenu } from "./profile-card-menu";

type Props = {
  profiles: SyncRecord[];
  busy: boolean;
  loadFailed: boolean;
  hasConflict: boolean;
  onRefresh: () => void;
  onDelete: (row: SyncRecord) => void;
};

export function ProfileList({
  profiles,
  busy,
  loadFailed,
  hasConflict,
  onRefresh,
  onDelete,
}: Props) {
  return (
    <section aria-label="Interview profiles" className="space-y-4">
      <div className="flex items-center justify-between gap-3">
        <div>
          <h2 className="text-sm font-semibold text-ink">
            Profiles{" "}
            <span className="ml-1 text-ink-tertiary">{profiles.length}</span>
          </h2>
          <p className="mt-1 text-xs text-ink-tertiary">
            Your role-specific context presets
          </p>
        </div>
        <Link
          href="/dashboard/profiles/new"
          aria-disabled={busy || loadFailed || hasConflict}
          className="inline-flex h-8.5 items-center justify-center gap-1.5 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-3 text-[12px] font-semibold text-brand-fg shadow-btn-3d transition-all hover:-translate-y-0.5 hover:shadow-btn-3d-hover aria-disabled:pointer-events-none aria-disabled:opacity-60"
        >
          <Plus className="size-3.5" /> New profile
        </Link>
      </div>
      {profiles.length ? (
        <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
          {profiles.map((row) => (
            <ProfileCard
              key={row.record_key}
              row={row}
              deleteDisabled={busy || hasConflict}
              onDelete={() => onDelete(row)}
            />
          ))}
        </div>
      ) : loadFailed ? (
        <Deck className="flex min-h-[360px] flex-col items-center justify-center p-8 text-center">
          <div className="flex size-12 items-center justify-center rounded-2xl border border-danger/20 bg-danger/[0.06] text-danger">
            <AlertCircle className="size-5" />
          </div>
          <h3 className="mt-4 text-base font-semibold text-ink">
            Profiles couldn’t load
          </h3>
          <p className="mt-1 max-w-sm text-sm leading-relaxed text-ink-tertiary">
            Check your connection and retry. Your saved profiles remain in the
            cloud.
          </p>
          <Button
            tone="outline"
            className="mt-5"
            disabled={busy}
            onClick={onRefresh}
          >
            <RefreshCw className="size-3.5" /> Try again
          </Button>
        </Deck>
      ) : (
        <EmptyProfiles />
      )}
    </section>
  );
}

function ProfileCard({
  row,
  deleteDisabled,
  onDelete,
}: {
  row: SyncRecord;
  deleteDisabled: boolean;
  onDelete: () => void;
}) {
  const id = row.record_key.slice("profile:".length);
  const name = String(row.payload.profileName || "Untitled profile");
  const subtitle = String(
    row.payload.role ||
      row.payload.companyName ||
      row.payload.industry ||
      "General context",
  );
  const meetingType = String(row.payload.meetingType || "Interview");
  const normalizedType = meetingType.toLowerCase();
  const artwork =
    normalizedType.includes("presentation") ||
    normalizedType.includes("workshop")
      ? "/images/profiles/demo-project-review.webp"
      : normalizedType.includes("interview")
        ? "/images/profiles/demo-team-sync.webp"
        : "/images/profiles/demo-client-call.webp";
  return (
    <article
      key={row.record_key}
      className="group relative overflow-visible rounded-2xl border border-hairline-subtle bg-surface-overlay p-4 transition-[border-color,transform,box-shadow] duration-200 ease-out hover:-translate-y-0.5 hover:border-white/[0.09] hover:shadow-panel [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:shadow-xs [html[data-theme=light]_&]:hover:border-black/[0.14] motion-reduce:transform-none"
    >
      <div className="relative mb-4 h-36 overflow-hidden rounded-xl bg-[#111] [html[data-theme=light]_&]:bg-[#FAF7F2] ring-1 ring-inset ring-white/[0.05] [html[data-theme=light]_&]:ring-black/[0.06]">
        <Image
          src={artwork}
          alt=""
          aria-hidden="true"
          width={724}
          height={444}
          unoptimized
          className="h-full w-full object-cover transition-transform duration-500 ease-out group-hover:scale-[1.03] motion-reduce:transform-none motion-reduce:transition-none"
        />
        <div
          aria-hidden="true"
          className="absolute inset-0 bg-gradient-to-t from-[#101010]/75 via-transparent to-transparent"
        />
        <span className="absolute bottom-2.5 left-2.5 rounded-full border border-white/10 bg-black/40 px-2.5 py-1 text-[10px] font-semibold text-white/90 backdrop-blur-sm">
          {meetingType}
        </span>
      </div>
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0">
          <h3 className="truncate text-[15px] font-semibold tracking-tight text-ink">
            <Link
              href={`/dashboard/profiles/${id}`}
              className="outline-none after:absolute after:inset-0 after:rounded-2xl focus-visible:after:ring-2 focus-visible:after:ring-brand-400"
            >
              {name}
            </Link>
          </h3>
          <p className="mt-1 truncate text-xs text-ink-tertiary">{subtitle}</p>
        </div>
        <ProfileCardMenu
          profileId={id}
          name={name}
          deleteDisabled={deleteDisabled}
          onDelete={onDelete}
        />
      </div>
    </article>
  );
}

function EmptyProfiles() {
  return (
    <Deck className="flex min-h-[440px] flex-col items-center justify-center overflow-hidden px-6 py-10 text-center sm:min-h-[500px]">
      <div className="max-w-xl">
        <h3 className="font-display text-xl font-bold text-ink sm:text-2xl">
          Prepare for your next interview
        </h3>
        <p className="mx-auto mt-2 max-w-lg text-sm leading-relaxed text-ink-secondary">
          Add your experience, target role, and relevant context so Copilot can
          deliver sharper, more personal answers.
        </p>
      </div>
      <div
        className="profile-demo-stage relative my-5 h-[190px] w-full max-w-[760px] sm:h-[230px]"
        aria-hidden="true"
      >
        <article className="profile-demo-card profile-demo-card-left absolute left-1/2 top-[6%] flex h-[83%] w-[35%] flex-col rounded-2xl border border-white/15 bg-[#151515] p-2.5 text-left shadow-[0_18px_35px_rgba(0,0,0,.28)] sm:p-3 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:shadow-[0_18px_35px_rgba(0,0,0,.08)]">
          <div className="relative min-h-0 flex-1 overflow-hidden rounded-xl border border-white/10 [html[data-theme=light]_&]:border-black/[0.06]">
            <Image
              src="/images/profiles/demo-team-sync.webp"
              alt=""
              fill
              sizes="(max-width: 640px) 35vw, 250px"
              unoptimized
              className="object-cover"
            />
          </div>
          <p className="mt-2 truncate text-[clamp(9px,1.5vw,13px)] font-semibold leading-tight text-white/95 [html[data-theme=light]_&]:text-[#171717]">
            Product Ops Lead
          </p>
          <p className="mt-1 truncate text-[clamp(8px,1.3vw,11px)] leading-tight text-white/60 [html[data-theme=light]_&]:text-neutral-500">
            Acme Studio
          </p>
        </article>
        <article className="profile-demo-card profile-demo-card-center absolute left-1/2 top-[6%] flex h-[83%] w-[35%] flex-col rounded-2xl border border-white/20 bg-[#171717] p-2.5 text-left shadow-[0_20px_42px_rgba(0,0,0,.38)] sm:p-3 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:shadow-[0_20px_42px_rgba(0,0,0,.1)]">
          <div className="relative min-h-0 flex-1 overflow-hidden rounded-xl border border-white/10 [html[data-theme=light]_&]:border-black/[0.06]">
            <Image
              src="/images/profiles/demo-project-review.webp"
              alt=""
              fill
              sizes="(max-width: 640px) 35vw, 260px"
              unoptimized
              className="object-cover"
            />
          </div>
          <p className="mt-2 truncate text-[clamp(9px,1.5vw,13px)] font-semibold leading-tight text-white/95 [html[data-theme=light]_&]:text-[#171717]">
            Engineering Manager
          </p>
          <p className="mt-1 truncate text-[clamp(8px,1.3vw,11px)] leading-tight text-white/60 [html[data-theme=light]_&]:text-neutral-500">
            Northstar Labs
          </p>
        </article>
        <article className="profile-demo-card profile-demo-card-right absolute left-1/2 top-[6%] flex h-[83%] w-[35%] flex-col rounded-2xl border border-white/15 bg-[#151515] p-2.5 text-left shadow-[0_18px_35px_rgba(0,0,0,.28)] sm:p-3 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:shadow-[0_18px_35px_rgba(0,0,0,.08)]">
          <div className="relative min-h-0 flex-1 overflow-hidden rounded-xl border border-white/10 [html[data-theme=light]_&]:border-black/[0.06]">
            <Image
              src="/images/profiles/demo-client-call.webp"
              alt=""
              fill
              sizes="(max-width: 640px) 35vw, 250px"
              unoptimized
              className="object-cover"
            />
          </div>
          <p className="mt-2 truncate text-[clamp(9px,1.5vw,13px)] font-semibold leading-tight text-white/95 [html[data-theme=light]_&]:text-[#171717]">
            Client Partner
          </p>
          <p className="mt-1 truncate text-[clamp(8px,1.3vw,11px)] leading-tight text-white/60 [html[data-theme=light]_&]:text-neutral-500">
            Meridian Co.
          </p>
        </article>
      </div>
      <Link
        href="/dashboard/profiles/new"
        className="inline-flex h-11 items-center justify-center gap-2 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-6 text-sm font-semibold text-brand-fg shadow-btn-3d transition-all hover:-translate-y-0.5 hover:shadow-btn-3d-hover"
      >
        <Plus className="size-4" /> New profile
      </Link>
    </Deck>
  );
}
