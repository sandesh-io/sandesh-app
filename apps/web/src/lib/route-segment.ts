"use client";

import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";

// The web app ships as a static export (next.config.ts `output: "export"`), so
// every dynamic route prerenders exactly ONE placeholder page — /campaigns/_,
// /join/_ and so on. See each dynamic route's page.tsx. Cloudflare rewrites the
// real path onto that file (public/_redirects), which means the route params
// baked into the build are always "_" and never the id the user asked for.
//
// Reading window.location instead of useParams() is what makes that safe: the
// browser URL is the only thing that knows which record this is. Both hooks
// re-read on client-side navigation by depending on usePathname().

/**
 * The browser's real pathname.
 *
 * Falls back to the router's pathname for the first render — window does not
 * exist during prerender, and reading it during hydration would mismatch the
 * server HTML.
 */
export function useRealPathname(): string {
  const routerPathname = usePathname();
  const [browserPathname, setBrowserPathname] = useState<string | null>(null);

  useEffect(() => {
    setBrowserPathname(window.location.pathname);
  }, [routerPathname]);

  return browserPathname ?? routerPathname;
}

/**
 * The last path segment — the record id (or invite token) for a dynamic route.
 *
 * Returns null until the browser has been read. Callers must render a loading
 * state for that first pass rather than fetching: the placeholder "_" is not a
 * real record, and these routes use the segment for writes (POST/PATCH/DELETE),
 * not only the initial GET.
 */
export function useRouteSegment(): string | null {
  const routerPathname = usePathname();
  const [segment, setSegment] = useState<string | null>(null);

  useEffect(() => {
    const parts = window.location.pathname.split("/").filter(Boolean);
    setSegment(decodeURIComponent(parts[parts.length - 1] ?? ""));
  }, [routerPathname]);

  return segment;
}
