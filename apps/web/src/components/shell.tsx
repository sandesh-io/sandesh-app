"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { ReactNode, useEffect, useState } from "react";
import { api, clearSession, getStoredUser, getToken } from "@/lib/api";
import { Settings } from "@/lib/types";

const NAV = [
  { href: "/", label: "Dashboard" },
  { href: "/campaigns", label: "Campaigns" },
  { href: "/templates", label: "Templates" },
  { href: "/contacts", label: "Contacts" },
  { href: "/inbox", label: "Inbox" },
  { href: "/settings", label: "Settings" },
];

const PUBLIC_PATHS = ["/login", "/signup"];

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
  const isPublic = PUBLIC_PATHS.includes(pathname) || pathname.startsWith("/join/");
  const [ready, setReady] = useState(false);
  const [mode, setMode] = useState<"mock" | "live" | null>(null);
  const [user, setUser] = useState<{ name: string; email: string } | null>(null);

  useEffect(() => {
    if (isPublic) {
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
      .then((s) => setMode(s.mode))
      .catch(() => setMode(null));
  }, [isPublic, pathname, router]);

  function signOut() {
    clearSession();
    router.replace("/login");
  }

  if (isPublic) {
    return <main className="min-h-screen px-4">{children}</main>;
  }

  if (!ready) return null;

  return (
    <div className="flex min-h-screen gap-2 p-3">
      {/* Floating sidebar bubble */}
      <aside className="shadow-candy-lg sticky top-3 hidden max-h-[calc(100vh-1.5rem)] w-60 shrink-0 flex-col self-start rounded-3xl border border-line bg-card px-4 py-6 md:flex">
        <Link href="/" className="mb-8 block px-2">
          <Wordmark />
        </Link>
        <nav aria-label="Main" className="flex flex-1 flex-col gap-1">
          {NAV.map((item) => {
            const active = item.href === "/" ? pathname === "/" : pathname.startsWith(item.href);
            return (
              <Link
                key={item.href}
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={`springy flex min-h-[44px] items-center gap-3 rounded-full px-4 py-2.5 text-sm ${
                  active
                    ? "bg-accent font-semibold text-white shadow-candy"
                    : "font-medium text-ink-secondary hover:bg-subtle hover:text-ink"
                }`}
              >
                <span aria-hidden className={`size-1.5 rounded-full ${active ? "bg-white" : "bg-line-strong"}`} />
                {item.label}
              </Link>
            );
          })}
        </nav>

        <div className="space-y-3 border-t border-line pt-4">
          {mode && (
            <p className={`readout flex items-center gap-2 px-2 ${mode === "live" ? "text-success" : "text-warning"}`}>
              <span aria-hidden className="inline-block size-2 rounded-full bg-current" />
              {mode === "live" ? "Live · Meta Cloud API" : "Mock · no Meta account"}
            </p>
          )}
          {user && (
            <div className="flex items-center justify-between gap-2 rounded-2xl bg-subtle px-3 py-2">
              <span className="truncate text-xs font-medium text-ink-secondary" title={user.email}>{user.name}</span>
              <button onClick={signOut} className="readout min-h-[32px] rounded-full px-2 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-ink">
                Sign out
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
            <button onClick={signOut} className="readout min-h-[40px] px-2 text-ink-muted">Sign out</button>
          </div>
          <nav aria-label="Main" className="-mx-1 mt-2 flex gap-1 overflow-x-auto pb-2">
            {NAV.map((item) => {
              const active = item.href === "/" ? pathname === "/" : pathname.startsWith(item.href);
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  aria-current={active ? "page" : undefined}
                  className={`flex min-h-[40px] items-center whitespace-nowrap rounded-full px-4 py-2 text-sm ${
                    active ? "bg-accent font-semibold text-white" : "font-medium text-ink-secondary"
                  }`}
                >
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
