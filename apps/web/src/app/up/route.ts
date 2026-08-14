// Liveness probe for the container and the edge proxy. Mirrors the API's /up
// so both apps answer the same path. Deliberately dependency-free: it must say
// "this process serves requests", not "the API is reachable" — a healthcheck
// that fails when the API is down would take the login page down with it.

// force-static, not force-dynamic: `output: "export"` refuses a route handler
// that could read the request. Nothing here does — the body is a constant — so
// it exports to a plain file at out/up and the probe keeps answering.
export const dynamic = "force-static";

export function GET() {
  return new Response("ok", {
    status: 200,
    headers: { "content-type": "text/plain", "cache-control": "no-store" },
  });
}
