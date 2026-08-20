"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { ReactNode, useEffect, useState } from "react";
import {
  AdminNotificationsIndex,
  AdminUser,
  adminApi,
  clearAdminSession,
  getAdminToken,
  getStoredAdmin,
} from "@/lib/admin-api";
import { useRealPathname } from "@/lib/route-segment";

type IconProps = { className?: string };

// Line icons — 20×20, 1.7 stroke, rounded caps. Same house style as the tenant shell.
const ICONS: Record<string, (p: IconProps) => ReactNode> = {
  "/admin": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <rect x="2.75" y="2.75" width="6" height="6" rx="1.6" />
      <rect x="11.25" y="2.75" width="6" height="4" rx="1.6" />
      <rect x="11.25" y="9.25" width="6" height="8" rx="1.6" />
      <rect x="2.75" y="11.75" width="6" height="5.5" rx="1.6" />
    </svg>
  ),
  "/admin/workspaces": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <path d="M3 17.25V4.6c0-1 .8-1.85 1.85-1.85h5.3c1 0 1.85.8 1.85 1.85v12.65" />
      <path d="M12 8h3.2c1 0 1.8.8 1.8 1.8v7.45M2 17.25h16" />
      <path d="M5.75 5.75h2M5.75 8.75h2M5.75 11.75h2" />
    </svg>
  ),
  "/admin/users": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="7.5" cy="7" r="2.75" />
      <path d="M2.75 16c.4-2.8 2.4-4.5 4.75-4.5S11.85 13.2 12.25 16" />
      <path d="M13 4.4a2.6 2.6 0 0 1 0 5.05M14.5 15.4c-.2-1.9-1-3.3-2.3-4.15" />
    </svg>
  ),
  "/admin/templates": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <rect x="3" y="2.75" width="14" height="14.5" rx="2.4" />
      <path d="M6.5 6.5h7M6.5 10h7M6.5 13.5h4.5" />
    </svg>
  ),
  "/admin/billing": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <rect x="2.5" y="4.25" width="15" height="11.5" rx="2.2" />
      <path d="M2.5 8h15M5.5 12.25h3.5" />
    </svg>
  ),
  "/admin/notifications": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <path d="M10 3a4.6 4.6 0 0 0-4.6 4.6c0 3.6-1.1 4.7-1.9 5.4-.3.3-.1.9.4.9h12.2c.5 0 .7-.6.4-.9-.8-.7-1.9-1.8-1.9-5.4A4.6 4.6 0 0 0 10 3Z" />
      <path d="M8.3 16.3a1.8 1.8 0 0 0 3.4 0" />
    </svg>
  ),
  "/admin/settings": (p) => (
    <svg viewBox="0 0 20 20" className={p.className} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="10" cy="10" r="2.6" />
      <path d="M10 2.5v1.8M10 15.7v1.8M4.7 4.7l1.3 1.3M14 14l1.3 1.3M2.5 10h1.8M15.7 10h1.8M4.7 15.3 6 14M14 6l1.3-1.3" />
    </svg>
  ),
};

const NAV = [
  { href: "/admin", label: "Dashboard" },
  { href: "/admin/workspaces", label: "Workspaces" },
  { href: "/admin/users", label: "Users" },
  { href: "/admin/templates", label: "Template requests" },
  { href: "/admin/billing", label: "Payments & billing" },
  { href: "/admin/notifications", label: "Notifications" },
  { href: "/admin/settings", label: "Settings" },
];

const COLLAPSE_KEY = "sandesh.admin.sidebar-collapsed";

// Operator mark — inverted so you always know you're in the cross-tenant
// console, never in a tenant workspace.
function OperatorMark() {
  return (
    <span aria-hidden className="grid size-9 shrink-0 place-items-center rounded-xl bg-white/15 text-base font-bold text-white">
      स
    </span>
  );
}

function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return "?";
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
}

// "General / Section / Detail" trail for the top bar.
function crumbsFor(pathname: string): { label: string; href?: string }[] {
  const section = NAV.filter((n) => n.href !== "/admin").find((n) => pathname.startsWith(n.href));
  if (!section) return [{ label: "Dashboard" }];
  const rest = pathname.slice(section.href.length).split("/").filter(Boolean);
  if (rest.length === 0) return [{ label: section.label }];
  return [{ label: section.label, href: section.href }, { label: `#${rest[0]}` }];
}

export default function AdminLayout({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  // Section matching below only needs the prefix, which the router's pathname
  // always gets right. The detail crumb renders the record id, and on a
  // statically exported detail route the router's params are the placeholder
  // "_" — so that one reads the browser URL instead.
  const realPathname = useRealPathname();
  const router = useRouter();
  const isLogin = pathname === "/admin/login";
  const [ready, setReady] = useState(false);
  const [admin, setAdmin] = useState<AdminUser | null>(null);
  const [collapsed, setCollapsed] = useState(false);
  const [pending, setPending] = useState(0);

  useEffect(() => {
    if (isLogin) {
      // Signed-in operators skip the form — same rule as the tenant shell.
      if (getAdminToken()) {
        router.replace("/admin");
        return;
      }
      setReady(true);
      return;
    }
    if (!getAdminToken()) {
      router.replace("/admin/login");
      return;
    }
    setAdmin(getStoredAdmin());
    setCollapsed(localStorage.getItem(COLLAPSE_KEY) === "1");
    setReady(true);
  }, [isLogin, pathname, router]);

  // Attention badge: templates awaiting review. Refreshed on navigation.
  useEffect(() => {
    if (isLogin || !getAdminToken()) return;
    adminApi<AdminNotificationsIndex>("/admin/notifications")
      .then((n) => setPending(n.pending_templates))
      .catch(() => {});
  }, [isLogin, pathname]);

  function toggleSidebar() {
    setCollapsed((c) => {
      localStorage.setItem(COLLAPSE_KEY, c ? "0" : "1");
      return !c;
    });
  }

  function signOut() {
    clearAdminSession();
    router.replace("/admin/login");
  }

  if (!ready) return null;

  if (isLogin) {
    return <main className="min-h-screen px-4">{children}</main>;
  }

  const isActive = (href: string) => (href === "/admin" ? pathname === "/admin" : pathname.startsWith(href));
  const crumbs = crumbsFor(realPathname);

  function NavRow({ href, label }: { href: string; label: string }) {
    const active = isActive(href);
    const Icon = ICONS[href];
    const badge = href === "/admin/notifications" && pending > 0;
    return (
      <Link
        href={href}
        aria-current={active ? "page" : undefined}
        title={collapsed ? label : undefined}
        className={`springy group relative flex min-h-[44px] items-center gap-3 rounded-2xl py-2.5 text-sm ${
          collapsed ? "justify-center px-0" : "pl-3 pr-3"
        } ${active ? "bg-white/15 font-semibold text-white" : "font-medium text-white/65 hover:bg-white/10 hover:text-white"}`}
      >
        {active && !collapsed && (
          <span aria-hidden className="absolute left-0 top-1/2 h-5 w-1 -translate-y-1/2 rounded-r-full bg-accent-bright" />
        )}
        <span aria-hidden className="relative grid size-7 shrink-0 place-items-center">
          {Icon?.({ className: "size-[19px]" })}
          {badge && collapsed && (
            <span className="absolute -right-0.5 -top-0.5 size-2 rounded-full bg-accent-bright" />
          )}
        </span>
        {!collapsed && (
          <>
            <span className="min-w-0 flex-1 truncate">{label}</span>
            {badge && (
              <span className="tabular rounded-full bg-accent-bright px-2 py-0.5 text-[11px] font-bold text-ink">
                {pending}
              </span>
            )}
          </>
        )}
      </Link>
    );
  }

  return (
    <div className="flex min-h-screen">
      {/* Inverted ink sidebar — the visual marker for "cross-tenant console".
          Fixed so it never scrolls with the page; the content pane pads past it. */}
      <aside
        className={`fixed inset-y-0 left-0 z-50 hidden flex-col bg-ink text-white transition-[width] duration-200 md:flex ${
          collapsed ? "w-[76px]" : "w-64"
        }`}
      >
        <div className={`flex items-center gap-2 pb-4 pt-5 ${collapsed ? "flex-col px-0" : "px-4"}`}>
          <Link href="/admin" className={`flex min-w-0 items-center gap-2.5 rounded-xl ${collapsed ? "" : "flex-1"}`}>
            <OperatorMark />
            {!collapsed && (
              <span className="flex min-w-0 items-start gap-1">
                <span className="truncate font-[family-name:var(--font-display)] text-lg font-bold tracking-tight text-white">
                  Sandesh
                </span>
                <sup className="mt-1 text-[9px] font-bold uppercase tracking-[0.12em] text-accent-bright">
                  Admin
                </sup>
              </span>
            )}
          </Link>
          <button
            onClick={toggleSidebar}
            aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
            title={collapsed ? "Expand sidebar" : "Collapse sidebar"}
            className="springy grid size-8 shrink-0 place-items-center rounded-full text-white/60 hover:bg-white/10 hover:text-white"
          >
            <svg
              viewBox="0 0 20 20"
              className={`size-[18px] transition-transform duration-200 ${collapsed ? "rotate-180" : ""}`}
              fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round"
            >
              <path d="M11.5 5.5 7 10l4.5 4.5" />
              <path d="M15 5.5 10.5 10l4.5 4.5" opacity="0.45" />
            </svg>
          </button>
        </div>

        {!collapsed && <p className="readout mb-1 px-5 text-white/40">General</p>}
        <nav aria-label="Operator console" className={`flex-1 space-y-1 overflow-y-auto pb-2 ${collapsed ? "px-3" : "px-3"}`}>
          {NAV.map((item) => (
            <NavRow key={item.href} href={item.href} label={item.label} />
          ))}
        </nav>

        <div className={`border-t border-white/10 pb-4 pt-3 ${collapsed ? "px-3" : "px-3"}`}>
          {admin && (
            <div className={`flex items-center gap-2.5 rounded-2xl p-2 ${collapsed ? "justify-center" : "bg-white/5"}`}>
              <span
                aria-hidden
                title={collapsed ? `${admin.name} · ${admin.role}` : undefined}
                className="grid size-9 shrink-0 place-items-center rounded-full bg-white/15 text-xs font-bold text-white"
              >
                {initials(admin.name)}
              </span>
              {!collapsed && (
                <>
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-xs font-semibold text-white">{admin.name}</p>
                    <p className="readout truncate text-white/50">{admin.role}</p>
                  </div>
                  <button
                    onClick={signOut}
                    aria-label="Sign out"
                    title="Sign out"
                    className="springy grid size-8 shrink-0 place-items-center rounded-full text-white/60 hover:bg-white/10 hover:text-white"
                  >
                    <svg viewBox="0 0 20 20" className="size-[18px]" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
                      <path d="M8 3.5H5.5A1.5 1.5 0 0 0 4 5v10a1.5 1.5 0 0 0 1.5 1.5H8" />
                      <path d="M12.5 13.5 16 10l-3.5-3.5M15.5 10H8" />
                    </svg>
                  </button>
                </>
              )}
            </div>
          )}
        </div>
      </aside>

      <div
        className={`flex min-w-0 flex-1 flex-col transition-[padding] duration-200 ${
          collapsed ? "md:pl-[76px]" : "md:pl-64"
        }`}
      >
        {/* Breadcrumb bar — General / <section> [/ detail] */}
        <header className="sticky top-0 z-40 hidden border-b border-line bg-card/95 backdrop-blur md:block">
          <div className="flex min-h-[56px] items-center gap-4 px-6">
            <nav aria-label="Breadcrumb">
              <ol className="flex items-center gap-2 text-sm">
                <li>
                  <Link href="/admin" className="font-medium text-ink-muted hover:text-ink">
                    General
                  </Link>
                </li>
                {crumbs.map((c, i) => (
                  <li key={i} className="flex items-center gap-2">
                    <span aria-hidden className="text-ink-muted/60">/</span>
                    {c.href ? (
                      <Link href={c.href} className="font-medium text-ink-muted hover:text-ink">
                        {c.label}
                      </Link>
                    ) : (
                      <span aria-current="page" className="font-semibold text-ink">
                        {c.label}
                      </span>
                    )}
                  </li>
                ))}
              </ol>
            </nav>
            {admin && (
              <p className="readout ml-auto hidden text-ink-muted lg:block">
                {admin.email}
              </p>
            )}
          </div>
        </header>

        {/* Mobile top bar */}
        <header className="sticky top-0 z-40 bg-ink text-white md:hidden">
          <div className="flex items-center justify-between px-4 py-3">
            <Link href="/admin" className="flex items-center gap-2.5">
              <OperatorMark />
              <span className="flex items-start gap-1">
                <span className="font-[family-name:var(--font-display)] text-lg font-bold tracking-tight">Sandesh</span>
                <sup className="mt-1 text-[9px] font-bold uppercase tracking-[0.12em] text-accent-bright">Admin</sup>
              </span>
            </Link>
            <button onClick={signOut} className="readout min-h-[40px] px-2 text-white/70">
              Sign out
            </button>
          </div>
          <nav aria-label="Operator console" className="flex gap-1 overflow-x-auto px-3 pb-3">
            {NAV.map((item) => {
              const active = isActive(item.href);
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  aria-current={active ? "page" : undefined}
                  className={`flex min-h-[40px] items-center gap-2 whitespace-nowrap rounded-full px-3.5 text-sm ${
                    active ? "bg-white/15 font-semibold text-white" : "font-medium text-white/65"
                  }`}
                >
                  {item.label}
                  {item.href === "/admin/notifications" && pending > 0 && (
                    <span className="tabular rounded-full bg-accent-bright px-1.5 py-0.5 text-[10px] font-bold text-ink">
                      {pending}
                    </span>
                  )}
                </Link>
              );
            })}
          </nav>
        </header>

        <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-8 md:px-8">{children}</main>
      </div>
    </div>
  );
}
