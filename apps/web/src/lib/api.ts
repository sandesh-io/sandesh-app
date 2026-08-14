// Thin client for the Rails API (apps/api, :3451) with bearer-token auth.

import { clearCampaignDraft } from "./campaign-draft";
import { request } from "./http";

const TOKEN_KEY = "sandesh.token";
const USER_KEY = "sandesh.user";

export { ApiError } from "./http";
export type { ApiErrorCode } from "./http";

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
  return request<T>(path, {
    init,
    token: getToken(),
    unauthorizedMessage: "Your session expired — sign in again.",
    onUnauthorized: () => {
      if (typeof window === "undefined") return false;
      clearSession();
      window.location.href = "/login";
      return true;
    },
  });
}
