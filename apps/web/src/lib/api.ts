// Thin client for the Rails API (apps/api, :3451) with bearer-token auth.

import { clearCampaignDraft } from "./campaign-draft";

const API_URL = process.env.NEXT_PUBLIC_API_URL ?? "http://localhost:3451";
const TOKEN_KEY = "sandesh.token";
const USER_KEY = "sandesh.user";

export class ApiError extends Error {
  status: number;
  /**
   * The decoded error response, kept whole. Some endpoints ship the affected
   * record alongside the message because the failure still moved state — number
   * verification is the clearest case: a request that errors may already have
   * sent a code, or have verified the line and failed only at registration. The
   * caller redraws from this instead of assuming nothing changed.
   */
  body: unknown;
  constructor(message: string, status: number, body: unknown = null) {
    super(message);
    this.status = status;
    this.body = body;
  }
}

export function getToken(): string | null {
  if (typeof window === "undefined") return null;
  return localStorage.getItem(TOKEN_KEY);
}

export function getStoredUser(): { name: string; email: string } | null {
  if (typeof window === "undefined") return null;
  const raw = localStorage.getItem(USER_KEY);
  return raw ? JSON.parse(raw) : null;
}

export function storeSession(token: string, user: { name: string; email: string }) {
  localStorage.setItem(TOKEN_KEY, token);
  localStorage.setItem(USER_KEY, JSON.stringify(user));
}

export function clearSession() {
  localStorage.removeItem(TOKEN_KEY);
  localStorage.removeItem(USER_KEY);
  clearCampaignDraft(); // a half-written campaign must not survive into the next sign-in
}

export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  let res: Response;
  const token = getToken();
  try {
    res = await fetch(`${API_URL}${path}`, {
      ...init,
      headers: {
        "Content-Type": "application/json",
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
        ...init?.headers,
      },
    });
  } catch {
    throw new ApiError("Can't reach the API — is it running on :3451? (cd apps/api && bin/dev)", 0);
  }

  if (res.status === 401 && typeof window !== "undefined" && !path.startsWith("/v1/auth/")) {
    clearSession();
    window.location.href = "/login";
    throw new ApiError("Session expired — sign in again.", 401);
  }

  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new ApiError(json.error ?? `Request failed (${res.status})`, res.status, json);
  return json as T;
}
