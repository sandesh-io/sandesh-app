"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { ReactNode, useEffect, useState, useSyncExternalStore } from "react";
import { api, clearSession, getStoredUser, getToken } from "@/lib/api";
import { getConnectivity, getServerConnectivity, subscribeConnectivity } from "@/lib/http";
import { Settings } from "@/lib/types";
import { NotificationBell } from "@/components/notification-bell";

type IconProps = { className?: string };

// Line icons — 20×20, 1.7 stroke, rounded caps. Matches notification-bell house style.
const ICONS: Record<string, (p: IconProps) => ReactNode> = {
  "/": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <rect x="2.75" y="2.75" width="6" height="6" rx="1.6" />
      <rect x="11.25" y="2.75" width="6" height="4" rx="1.6" />
      <rect x="11.25" y="9.25" width="6" height="8" rx="1.6" />
      <rect x="2.75" y="11.75" width="6" height="5.5" rx="1.6" />
    </svg>
  ),
  "/campaigns": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <path d="M3 8.5 16.5 3.2c.5-.2 1 .2.9.8L15 15.9c-.1.6-.8.8-1.2.3l-3.1-3.4" />
      <path d="M3 8.5 10.7 12.8 8.9 17c-.2.5-.9.4-1-.1L7 12.6" />
    </svg>
  ),
  "/templates": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <rect x="3" y="2.75" width="14" height="14.5" rx="2.4" />
      <path d="M6.5 6.5h7M6.5 10h7M6.5 13.5h4.5" />
    </svg>
  ),
  "/contacts": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="7.5" cy="7" r="2.75" />
      <path d="M2.75 16c.4-2.8 2.4-4.5 4.75-4.5S11.85 13.2 12.25 16" />
      <path d="M13 4.4a2.6 2.6 0 0 1 0 5.05M14.5 15.4c-.2-1.9-1-3.3-2.3-4.15" />
    </svg>
  ),
  "/inbox": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <path d="M3 11.5 5 4.2c.2-.8.9-1.2 1.7-1.2h6.6c.8 0 1.5.4 1.7 1.2l2 7.3" />
      <path d="M3 11.5h4l1 2h4l1-2h4v3.3c0 1.1-.9 2-2 2H5c-1.1 0-2-.9-2-2v-3.3Z" />
    </svg>
  ),
  "/settings": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="10" cy="10" r="2.6" />
      <path d="M10 2.5v1.8M10 15.7v1.8M4.7 4.7l1.3 1.3M14 14l1.3 1.3M2.5 10h1.8M15.7 10h1.8M4.7 15.3 6 14M14 6l1.3-1.3" />
    </svg>
  ),
};

const NAV = [
  { href: "/", label: "Dashboard" },
  { href: "/campaigns", label: "Campaigns" },
  { href: "/templates", label: "Templates" },
  { href: "/contacts", label: "Contacts" },
  { href: "/inbox", label: "Inbox" },
  { href: "/settings", label: "Settings" },
];

const PUBLIC_PATHS = ["/login", "/signup"];

// Signed in, but no chrome: the onboarding gate is the whole screen. Rendering
// the sidebar here would offer nav links that immediately bounce back.
const ONBOARDING_PATH = "/onboarding";

// Initials for the avatar — first + last word, uppercased.
function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return "?";
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
}

// Wordmark: chat-bubble mark — this is a messaging product and it should look like one.
function Wordmark({ compact = false }: { compact?: boolean }) {
  return (
    <span className="flex items-center gap-2.5">
      <span aria-hidden className={`relative flex items-center justify-center rounded-2xl bg-accent font-bold text-white shadow-candy ${compact ? "size-8 text-base" : "size-10 text-lg"}`}>
        स
        <span className="absolute -bottom-1 left-1.5 size-2.5 rotate-45 rounded-[3px] bg-accent" />
      </span>
      <span className={`font-[family-name:var(--font-display)] font-bold tracking-tight text-ink ${compact ? "text-lg" : "text-2xl"}`}>
        Sandesh
      </span>
    </span>
  );
}

export function Shell({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const router = useRouter();
  // The operator console (/admin) ships its own chrome + auth — stay out of its way.
  const isAdmin = pathname.startsWith("/admin");
  const isPublic = PUBLIC_PATHS.includes(pathname) || pathname.startsWith("/join/");
  // /login and /signup only — a signed-in user following an invite link still
  // needs to see /join/:token to accept it.
  const isAuthPath = PUBLIC_PATHS.includes(pathname);
  const isOnboarding = pathname === ONBOARDING_PATH;
  const [ready, setReady] = useState(false);
  const [mode, setMode] = useState<"mock" | "live" | null>(null);
  const [user, setUser] = useState<{ name: string; email: string } | null>(null);
  const connectivity = useSyncExternalStore(subscribeConnectivity, getConnectivity, getServerConnectivity);

  useEffect(() => {
    if (isAdmin) return;
    if (isPublic) {
      // Already signed in? The auth screens have nothing left to offer, and
      // submitting them would only mint a second token over the live one.
      if (isAuthPath && getToken()) {
        router.replace("/");
        return;
      }
      setReady(true);
      return;
    }
    if (!getToken()) {
      router.replace("/login");
      return;
    }
    setUser(getStoredUser());
    setReady(true);
    api<Settings>("/v1/settings")
      .then((s) => {
        setMode(s.mode);
        // A workspace with no connection has no numbers, no templates and
        // nobody to message — every screen behind the gate would be empty and
        // every action would fail. `needs_onboarding` is false the moment they
        // connect OR explicitly choose demo mode, so nobody is asked twice.
        if (s.needs_onboarding && !isOnboarding) router.replace(ONBOARDING_PATH);
      })
      .catch(() => setMode(null));
  }, [isAdmin, isPublic, isAuthPath, isOnboarding, pathname, router]);

  function signOut() {
    clearSession();
    router.replace("/login");
  }

  if (isAdmin) return <>{children}</>;

  // Nothing renders until the effect has decided — otherwise a signed-in user
  // sees the sign-in form flash before the redirect lands.
  if (!ready) return null;

  if (isPublic) {
    return <main className="min-h-screen px-4">{children}</main>;
  }

  // The gate keeps the screen to itself — but only while the API answers. With
  // the API unreachable the gate can't be passed anyway, and a bare error card
  // on an empty page leaves no nav and no way to sign out, so the chrome comes
  // back for the duration of the outage.
  if (isOnboarding && connectivity === "online") {
    return <main className="mx-auto w-full max-w-6xl px-4">{children}</main>;
  }

  const isActive = (href: string) => (href === "/" ? pathname === "/" : pathname.startsWith(href));

  function NavRow({ href, label }: { href: string; label: string }) {
    const active = isActive(href);
    const Icon = ICONS[href];
    return (
      <Link
        href={href}
        aria-current={active ? "page" : undefined}
        className={`springy group relative flex min-h-[44px] items-center gap-3 rounded-2xl py-2.5 pl-3 pr-4 text-sm ${
          active
            ? "bg-accent font-semibold text-white shadow-candy"
            : "font-medium text-ink-secondary hover:bg-subtle hover:text-ink"
        }`}
      >
        {active && (
          <span aria-hidden className="absolute left-0 top-1/2 h-5 w-1 -translate-y-1/2 rounded-r-full bg-white/80" />
        )}
        <span
          aria-hidden
          className={`grid size-7 shrink-0 place-items-center rounded-xl transition-colors ${
            active ? "bg-white/20 text-white" : "bg-subtle text-accent group-hover:bg-white"
          }`}
        >
          {Icon?.({ className: "size-[18px]" })}
        </span>
        {label}
      </Link>
    );
  }

  const mainNav = NAV.filter((n) => n.href !== "/settings");
  const settingsNav = NAV.find((n) => n.href === "/settings");

  return (
    <div className="flex min-h-screen gap-2 p-3">
      {/* Floating full-height sidebar bubble */}
      <aside className="shadow-candy-lg sticky top-3 hidden h-[calc(100vh-1.5rem)] w-64 shrink-0 flex-col self-start overflow-hidden rounded-3xl border border-line bg-card md:flex">
        <div className="flex items-center justify-between gap-1 px-5 pb-4 pt-6">
          <Link href="/" className="block">
            <Wordmark />
          </Link>
          <NotificationBell align="left" />
        </div>

        {/* Primary action */}
        <div className="px-4 pb-2">
          <Link
            href="/campaigns/new"
            className="springy flex min-h-[44px] items-center justify-center gap-2 rounded-2xl bg-gradient-to-r from-accent to-accent-strong px-4 text-sm font-semibold text-white shadow-candy"
          >
            <svg aria-hidden viewBox="0 0 20 20" className="size-[18px]" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
              <path d="M10 4.5v11M4.5 10h11" />
            </svg>
            New campaign
          </Link>
        </div>

        <p className="readout mb-1 mt-3 px-6 text-ink-muted">Menu</p>
        <nav aria-label="Main" className="flex-1 space-y-1 overflow-y-auto px-3 pb-2">
          {mainNav.map((item) => (
            <NavRow key={item.href} href={item.href} label={item.label} />
          ))}
        </nav>

        <div className="space-y-3 border-t border-line px-3 pb-4 pt-3">
          {settingsNav && <NavRow href={settingsNav.href} label={settingsNav.label} />}
          {mode && (
            <div
              className={`readout flex items-center gap-2.5 rounded-full px-3 py-1.5 ${
                mode === "live" ? "bg-success-soft text-success" : "bg-warning-soft text-warning"
              }`}
            >
              <span aria-hidden className={`relative inline-flex size-2 shrink-0 rounded-full bg-current ${mode === "live" ? "live-dot" : ""}`} />
              {mode === "live" ? "Live · Meta Cloud API" : "Mock · no Meta account"}
            </div>
          )}
          {user && (
            <div className="flex items-center gap-2.5 rounded-2xl bg-subtle p-2">
              <span
                aria-hidden
                className="grid size-9 shrink-0 place-items-center rounded-full bg-accent text-xs font-bold text-white shadow-candy"
              >
                {initials(user.name)}
              </span>
              <div className="min-w-0 flex-1">
                <p className="truncate text-xs font-semibold text-ink">{user.name}</p>
                <p className="truncate text-[11px] text-ink-muted" title={user.email}>{user.email}</p>
              </div>
              <button
                onClick={signOut}
                aria-label="Sign out"
                title="Sign out"
                className="springy grid size-8 shrink-0 place-items-center rounded-full text-ink-muted transition-colors hover:bg-hovered hover:text-ink"
              >
                <svg viewBox="0 0 20 20" className="size-[18px]" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
                  <path d="M8 3.5H5.5A1.5 1.5 0 0 0 4 5v10a1.5 1.5 0 0 0 1.5 1.5H8" />
                  <path d="M12.5 13.5 16 10l-3.5-3.5M15.5 10H8" />
                </svg>
              </button>
            </div>
          )}
        </div>
      </aside>

      {/* Mobile top bar */}
      <div className="flex w-full min-w-0 flex-col">
        <header className="shadow-candy mb-2 rounded-3xl border border-line bg-card px-4 pt-3 md:hidden">
          <div className="flex items-center justify-between">
            <Link href="/" className="inline-block">
              <Wordmark compact />
            </Link>
            <div className="flex items-center gap-1">
              <NotificationBell align="right" />
              <button onClick={signOut} className="readout min-h-[40px] px-2 text-ink-muted">Sign out</button>
            </div>
          </div>
          <nav aria-label="Main" className="-mx-1 mt-2 flex gap-1 overflow-x-auto pb-2">
            {NAV.map((item) => {
              const active = item.href === "/" ? pathname === "/" : pathname.startsWith(item.href);
              const Icon = ICONS[item.href];
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  aria-current={active ? "page" : undefined}
                  className={`flex min-h-[40px] items-center gap-2 whitespace-nowrap rounded-full px-3.5 py-2 text-sm ${
                    active ? "bg-accent font-semibold text-white" : "font-medium text-ink-secondary"
                  }`}
                >
                  <span aria-hidden className={active ? "text-white" : "text-accent"}>{Icon?.({ className: "size-[18px]" })}</span>
                  {item.label}
                </Link>
              );
            })}
          </nav>
        </header>
        <main className="mx-auto w-full max-w-6xl flex-1 px-2 py-6 md:px-8">{children}</main>
      </div>
    </div>
  );
}
