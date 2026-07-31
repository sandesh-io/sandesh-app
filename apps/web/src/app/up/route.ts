// Liveness probe for the container and the edge proxy. Mirrors the API's /up
// so both apps answer the same path. Deliberately dependency-free: it must say
// "this process serves requests", not "the API is reachable" — a healthcheck
// that fails when the API is down would take the login page down with it.

export const dynamic = "force-dynamic";

export function GET() {
  return new Response("ok", {
    status: 200,
    headers: { "content-type": "text/plain", "cache-control": "no-store" },
  });
}
