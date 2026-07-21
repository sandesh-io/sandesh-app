"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { useRouter } from "next/navigation";
import { api } from "@/lib/api";
import { AppNotification, NotificationsResponse } from "@/lib/types";

function relativeTime(iso: string): string {
  const diff = Date.now() - new Date(iso).getTime();
  const m = Math.floor(diff / 60000);
  if (m < 1) return "just now";
  if (m < 60) return `${m}m ago`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h}h ago`;
  const d = Math.floor(h / 24);
  if (d < 7) return `${d}d ago`;
  return new Date(iso).toLocaleDateString(undefined, { day: "numeric", month: "short" });
}

const KIND_DOT: Record<AppNotification["kind"], string> = {
  campaign_completed: "bg-success",
  member_joined: "bg-accent",
  inbound_message: "bg-info",
  system: "bg-ink-muted",
};

const PANEL_WIDTH = 384; // max-w-sm, in px — needed up front to clamp against the viewport
const GUTTER = 12; // matches the shell's p-3 frame
const FLIP_THRESHOLD = 260; // below this much room underneath, open upwards instead

type Placement = { left: number; width: number; maxHeight: number } & (
  | { top: number; bottom?: never }
  | { bottom: number; top?: never }
);

/** Top-bar bell: polls in-app notifications, shows unread count, opens a panel. */
export function NotificationBell({ align = "left" }: { align?: "left" | "right" }) {
  const router = useRouter();
  const [items, setItems] = useState<AppNotification[]>([]);
  const [unread, setUnread] = useState(0);
  const [open, setOpen] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const buttonRef = useRef<HTMLButtonElement>(null);
  // The panel renders in a portal on document.body: the desktop sidebar is
  // `overflow-hidden` and only w-64, so an absolutely-positioned panel gets clipped.
  const [mounted, setMounted] = useState(false);
  const [placement, setPlacement] = useState<Placement | null>(null);

  useEffect(() => setMounted(true), []);

  const place = useCallback(() => {
    const anchor = buttonRef.current?.getBoundingClientRect();
    if (!anchor) return;
    const width = Math.min(PANEL_WIDTH, window.innerWidth - GUTTER * 2);
    const preferred = align === "right" ? anchor.right - width : anchor.left;
    const left = Math.min(Math.max(preferred, GUTTER), window.innerWidth - GUTTER - width);

    const below = window.innerHeight - anchor.bottom - 8 - GUTTER;
    const above = anchor.top - 8 - GUTTER;
    const cap = window.innerHeight * 0.7;
    // Floor the height so a short viewport scrolls the list rather than collapsing the panel.
    const fit = (room: number) => Math.max(Math.min(room, cap), 160);
    setPlacement(
      below < FLIP_THRESHOLD && above > below
        ? { left, width, maxHeight: fit(above), bottom: window.innerHeight - anchor.top + 8 }
        : { left, width, maxHeight: fit(below), top: anchor.bottom + 8 },
    );
  }, [align]);

  useEffect(() => {
    if (!open) return;
    place();
    // `true` so scrolls inside any ancestor (sidebar nav, page body) re-anchor the panel.
    window.addEventListener("scroll", place, true);
    window.addEventListener("resize", place);
    function onKey(e: KeyboardEvent) {
      if (e.key !== "Escape") return;
      setOpen(false);
      buttonRef.current?.focus();
    }
    document.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("scroll", place, true);
      window.removeEventListener("resize", place);
      document.removeEventListener("keydown", onKey);
    };
  }, [open, place]);

  const refresh = useCallback(async () => {
    try {
      const res = await api<NotificationsResponse>("/v1/notifications");
      setItems(res.items);
      setUnread(res.unread_count);
    } catch {
      /* bell stays quiet if the fetch fails — never break the shell */
    } finally {
      setLoaded(true);
    }
  }, []);

  useEffect(() => {
    refresh();
    const id = setInterval(refresh, 45_000);
    return () => clearInterval(id);
  }, [refresh]);

  async function markAllRead() {
    setItems((xs) => xs.map((n) => ({ ...n, read: true })));
    setUnread(0);
    try {
      await api("/v1/notifications/read_all", { method: "POST" });
    } catch {
      refresh();
    }
  }

  async function openItem(n: AppNotification) {
    setOpen(false);
    if (!n.read) {
      setItems((xs) => xs.map((x) => (x.id === n.id ? { ...x, read: true } : x)));
      setUnread((u) => Math.max(0, u - 1));
      api(`/v1/notifications/${n.id}/read`, { method: "PATCH" }).catch(() => {});
    }
    if (n.link) router.push(n.link);
  }

  return (
    <div className="relative">
      <button
        ref={buttonRef}
        type="button"
        onClick={() => setOpen((o) => !o)}
        aria-label={unread > 0 ? `Notifications, ${unread} unread` : "Notifications"}
        aria-expanded={open}
        className="springy relative flex size-10 items-center justify-center rounded-full text-ink-secondary hover:bg-subtle hover:text-ink"
      >
        <svg viewBox="0 0 20 20" className="size-5" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
          <path d="M10 3a4 4 0 0 0-4 4c0 3-1.2 4.5-2 5.3-.3.3-.1.7.3.7h11.4c.4 0 .6-.4.3-.7-.8-.8-2-2.3-2-5.3a4 4 0 0 0-4-4Z" />
          <path d="M8.5 16a1.6 1.6 0 0 0 3 0" />
        </svg>
        {unread > 0 && (
          <span className="absolute right-1.5 top-1.5 flex min-w-[16px] items-center justify-center rounded-full bg-accent px-1 text-[10px] font-bold leading-none text-white ring-2 ring-canvas">
            {unread > 9 ? "9+" : unread}
          </span>
        )}
      </button>

      {open && mounted && placement &&
        createPortal(
          <>
            <div className="fixed inset-0 z-40" aria-hidden onClick={() => setOpen(false)} />
            <div
              role="dialog"
              aria-label="Notifications"
              style={{
                left: placement.left,
                top: placement.top,
                bottom: placement.bottom,
                width: placement.width,
                maxHeight: placement.maxHeight,
              }}
              className="animate-pop-in shadow-candy-lg fixed z-50 flex flex-col overflow-hidden rounded-3xl border border-line bg-card"
            >
              <div className="flex shrink-0 items-center justify-between border-b border-line px-4 py-3">
                <h2 className="font-[family-name:var(--font-display)] font-bold text-ink">Notifications</h2>
                {unread > 0 && (
                  <button onClick={markAllRead} className="readout rounded-full px-2 py-1 text-accent-strong transition-colors hover:bg-accent-soft">
                    Mark all read
                  </button>
                )}
              </div>

              <div className="min-h-0 flex-1 overflow-y-auto">
                {!loaded ? (
                  <div className="space-y-2 p-3" role="status" aria-label="Loading notifications">
                    {[0, 1, 2].map((i) => (
                      <div key={i} className="h-14 animate-pulse rounded-2xl bg-hovered" />
                    ))}
                  </div>
                ) : items.length === 0 ? (
                  <div className="flex flex-col items-center px-6 py-12 text-center">
                    <span aria-hidden className="mb-3 flex size-11 items-center justify-center rounded-full bg-subtle text-ink-muted">
                      <svg viewBox="0 0 20 20" className="size-5" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
                        <path d="M10 3a4 4 0 0 0-4 4c0 3-1.2 4.5-2 5.3-.3.3-.1.7.3.7h11.4c.4 0 .6-.4.3-.7-.8-.8-2-2.3-2-5.3a4 4 0 0 0-4-4Z" />
                      </svg>
                    </span>
                    <p className="text-sm font-semibold text-ink">You&apos;re all caught up</p>
                    <p className="mt-1 text-xs text-ink-muted">Campaign results and team activity will show up here.</p>
                  </div>
                ) : (
                  <ul className="divide-y divide-line">
                    {items.map((n) => (
                      <li key={n.id}>
                        <button
                          onClick={() => openItem(n)}
                          className={`flex w-full items-start gap-3 px-4 py-3 text-left transition-colors hover:bg-subtle ${n.read ? "" : "bg-accent-soft/40"}`}
                        >
                          <span aria-hidden className={`mt-1.5 size-2 shrink-0 rounded-full ${n.read ? "bg-line-strong" : KIND_DOT[n.kind]}`} />
                          <span className="min-w-0 flex-1">
                            <span className={`block text-sm ${n.read ? "font-medium text-ink-secondary" : "font-semibold text-ink"}`}>{n.title}</span>
                            {n.body && <span className="mt-0.5 block truncate text-xs text-ink-muted">{n.body}</span>}
                            <span className="mt-0.5 block text-[11px] text-ink-muted">{relativeTime(n.created_at)}</span>
                          </span>
                          {!n.read && <span aria-label="Unread" className="mt-1 size-1.5 shrink-0 rounded-full bg-accent" />}
                        </button>
                      </li>
                    ))}
                  </ul>
                )}
              </div>
            </div>
          </>,
          document.body,
        )}
    </div>
  );
}
