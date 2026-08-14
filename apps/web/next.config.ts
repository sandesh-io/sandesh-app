import type { NextConfig } from "next";

// NEXT_PUBLIC_API_URL is inlined into the client bundle at build time, so a
// missing value does not fail at runtime — it silently ships a site that calls
// the localhost fallback in src/lib/http.ts and works for nobody. Cloudflare
// sets CF_PAGES=1 on its build container, and .env is gitignored so the Pages
// build genuinely has nothing else to fall back to. Fail the build instead.
if (process.env.CF_PAGES && !process.env.NEXT_PUBLIC_API_URL) {
  throw new Error(
    "NEXT_PUBLIC_API_URL is unset. Set it in the Cloudflare Pages project's " +
      "environment variables — without it the bundle calls http://localhost:3451.",
  );
}

const nextConfig: NextConfig = {
  // Fully static site into out/ — no Node.js server anywhere. The web app is
  // hosted on Cloudflare Pages as static assets, not a Worker; the Rails API is
  // the only server. Every page here is a client component that fetches through
  // src/lib/http.ts, so there is nothing to render on a server.
  //
  // Consequences worth knowing before adding code: no route handlers that read
  // the request, no Server Actions, no middleware, no ISR, no next/image
  // default loader, and every dynamic route needs generateStaticParams. See
  // node_modules/next/dist/docs/01-app/02-guides/static-exports.md.
  output: "export",
};

export default nextConfig;
