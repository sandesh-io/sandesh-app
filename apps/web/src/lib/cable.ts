// WebSocket transport for the inbox (docs/REALTIME.md).
//
// A WebSocket handshake is a GET the browser builds itself — there is nowhere
// to put an Authorization header, so the socket carries a separate one-minute
// ticket in the query string instead of the 30-day session token. See
// POST /v1/cable_ticket.

import { api } from "./api";

const API_URL = process.env.NEXT_PUBLIC_API_URL ?? "http://localhost:3451";

/** Kill switch. Anything but "off" leaves realtime on; polling stays either way. */
export const realtimeEnabled = process.env.NEXT_PUBLIC_REALTIME !== "off";

/**
 * Rails mounts the cable at /cable and kamal-proxy strips the /api prefix, so
 * the browser's URL is NEXT_PUBLIC_API_URL + "/cable" — the same base the REST
 * calls use, protocol swapped. Rails cannot build this itself: it never sees
 * the prefix the proxy removes.
 */
export function cableUrl(ticket: string): string {
  const base = API_URL.replace(/\/+$/, "").replace(/^http/, "ws");
  return `${base}/cable?ticket=${encodeURIComponent(ticket)}`;
}

export async function mintCableTicket(): Promise<string> {
  const { ticket } = await api<{ ticket: string; expires_in: number }>("/v1/cable_ticket", {
    method: "POST",
  });
  return ticket;
}
