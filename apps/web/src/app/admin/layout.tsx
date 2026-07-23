"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { ReactNode, useEffect, useState } from "react";
import { AdminUser, clearAdminSession, getAdminToken, getStoredAdmin } from "@/lib/admin-api";

const NAV = [
  { href: "/admin", label: "Dashboard" },
  { href: "/admin/workspaces", label: "Workspaces" },
  { href: "/admin/users", label: "Users" },
  { href: "/admin/templates", label: "Templates" },
];

// Operator wordmark — inverted mark so you always know you're in the
// cross-tenant console, never in a tenant workspace.
function OperatorWordmark() {
  return (
    <span className="flex items-center gap-2.5">
      <span aria-hidden className="grid size-8 shrink-0 place-items-center rounded-xl bg-white/15 text-base font-bold text-white">
        स
      </span>
      <span className="font-[family-name:var(--font-display)] text-lg font-bold tracking-tight text-white">Sandesh</span>
      <span className="readout rounded-full border border-white/35 px-2 py-1 text-white/80">Operator</span>
    </span>
  );
}

export default function AdminLayout({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const router = useRouter();
  const isLogin = pathname === "/admin/login";
  const [ready, setReady] = useState(false);
  const [admin, setAdmin] = useState<AdminUser | null>(null);

  useEffect(() => {
    if (isLogin) {
      setReady(true);
      return;
    }
    if (!getAdminToken()) {
      router.replace("/admin/login");
      return;
    }
    setAdmin(getStoredAdmin());
    setReady(true);
  }, [isLogin, pathname, router]);

  function signOut() {
    clearAdminSession();
    router.replace("/admin/login");
  }

  if (isLogin) {
    return <main className="min-h-screen px-4">{children}</main>;
  }

  if (!ready) return null;

  return (
    <div className="flex min-h-screen flex-col">
      {/* Inverted ink bar — the visual marker for "cross-tenant console". */}
      <header className="sticky top-0 z-40 bg-ink text-white shadow-candy">
        <div className="mx-auto flex w-full max-w-6xl flex-wrap items-center gap-x-6 gap-y-2 px-4 py-3 md:px-8">
          <Link href="/admin" className="rounded-xl">
            <OperatorWordmark />
          </Link>

          <nav aria-label="Operator console" className="flex items-center gap-1">
            {NAV.map((item) => {
              const active = item.href === "/admin" ? pathname === "/admin" : pathname.startsWith(item.href);
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  aria-current={active ? "page" : undefined}
                  className={`springy inline-flex min-h-[44px] items-center rounded-full px-4 text-sm ${
                    active
                      ? "bg-white/15 font-semibold text-white"
                      : "font-medium text-white/70 hover:bg-white/10 hover:text-white"
                  }`}
                >
                  {item.label}
                </Link>
              );
            })}
          </nav>

          <div className="ml-auto flex items-center gap-3">
            {admin && (
              <div className="hidden min-w-0 text-right sm:block">
                <p className="truncate text-xs font-semibold text-white">{admin.name}</p>
                <p className="readout truncate text-white/60">{admin.role}</p>
              </div>
            )}
            <button
              onClick={signOut}
              className="springy inline-flex min-h-[44px] items-center rounded-full border border-white/30 px-4 text-sm font-medium text-white/80 hover:bg-white/10 hover:text-white"
            >
              Sign out
            </button>
          </div>
        </div>
      </header>

      <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-8 md:px-8">{children}</main>
    </div>
  );
}
