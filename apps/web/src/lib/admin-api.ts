// Thin client for the operator (cross-tenant) admin API — separate token from
// the tenant session so an operator can stay signed into both sides at once.

const API_URL = process.env.NEXT_PUBLIC_API_URL ?? "http://localhost:3451";
const TOKEN_KEY = "sandesh.admin.token";
const USER_KEY = "sandesh.admin.user";

export class ApiError extends Error {
  status: number;
  constructor(message: string, status: number) {
    super(message);
    this.status = status;
  }
}

export interface AdminUser {
  name: string;
  email: string;
  role: string;
}

export function getAdminToken(): string | null {
  if (typeof window === "undefined") return null;
  return localStorage.getItem(TOKEN_KEY);
}

export function getStoredAdmin(): AdminUser | null {
  if (typeof window === "undefined") return null;
  const raw = localStorage.getItem(USER_KEY);
  return raw ? JSON.parse(raw) : null;
}

export function storeAdminSession(token: string, admin: AdminUser) {
  localStorage.setItem(TOKEN_KEY, token);
  localStorage.setItem(USER_KEY, JSON.stringify({ name: admin.name, email: admin.email, role: admin.role }));
}

export function clearAdminSession() {
  localStorage.removeItem(TOKEN_KEY);
  localStorage.removeItem(USER_KEY);
}

export async function adminApi<T>(path: string, init?: RequestInit): Promise<T> {
  let res: Response;
  const token = getAdminToken();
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

  if (res.status === 401 && typeof window !== "undefined" && !path.startsWith("/admin/auth/")) {
    clearAdminSession();
    window.location.href = "/admin/login";
    throw new ApiError("Operator session expired — sign in again.", 401);
  }

  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new ApiError(json.error ?? `Request failed (${res.status})`, res.status);
  return json as T;
}

// --- Shared payload shapes for the operator console -------------------------

export type QualityRating = "GREEN" | "YELLOW" | "RED" | null;

export interface AdminWorkspaceRow {
  id: number;
  name: string;
  live: boolean;
  mode: string;
  quality_rating: QualityRating;
  suspended: boolean;
  users: number;
  contacts: number;
  campaigns: number;
  created_at: string;
}

export interface AdminWorkspacesIndex {
  workspaces: AdminWorkspaceRow[];
  page: number;
  per_page: number;
  total: number;
  stats: {
    workspaces: number;
    live: number;
    suspended: number;
    contacts: number;
    campaigns: number;
  };
}

export interface AdminUserRow {
  id: number;
  name: string;
  email: string;
  role: string;
  disabled: boolean;
  workspace: { id: number; name: string };
  created_at: string;
}

export interface AdminUsersIndex {
  users: AdminUserRow[];
  page: number;
  per_page: number;
  total: number;
}

export interface AdminUserDetail extends AdminUserRow {
  disabled_at: string | null;
}

export type AdminTemplateStatus = "draft" | "pending" | "approved" | "rejected" | "paused";

export interface AdminTemplateButton {
  type: "quick_reply" | "url" | "phone";
  text: string;
  url?: string;
  phone?: string;
}

export interface AdminTemplateRow {
  id: number;
  name: string;
  language: string;
  category: string;
  status: AdminTemplateStatus;
  quality_rating: string | null;
  blocked: boolean;
  workspace: { id: number; name: string };
  created_at: string;
}

export interface AdminTemplatesIndex {
  templates: AdminTemplateRow[];
  page: number;
  per_page: number;
  total: number;
}

export interface AdminTemplateDetail extends AdminTemplateRow {
  body: string;
  header_type: string | null;
  header_text: string | null;
  footer_text: string | null;
  buttons: AdminTemplateButton[];
  variables: string[];
  sample_values: string[];
  rejected_reason: string | null;
  blocked_at: string | null;
  blocked_reason: string | null;
}

export interface AdminOnboardingPoint {
  date: string;
  workspaces: number;
  users: number;
}

export interface AdminDashboard {
  stats: {
    workspaces: number;
    live: number;
    suspended: number;
    users: number;
    contacts: number;
    campaigns: number;
    messages: number;
    pending_templates: number;
  };
  onboarding: AdminOnboardingPoint[];
  // Meta's rolling cap on NEW customer connections through our one app. Shared
  // by every tenant, so only the operator can see it whole — or act on it by
  // asking Meta to raise it.
  onboarding_capacity: {
    used: number;
    limit: number;
    remaining: number;
    window_days: number;
    at_cap: boolean;
    frees_at: string | null;
  };
  // Only the accounts with something to say. A list that includes healthy
  // tenants is a list nobody reads.
  unhealthy_wabas: WabaHealth[];
  recent_workspaces: {
    id: number;
    name: string;
    live: boolean;
    suspended: boolean;
    contacts: number;
    campaigns: number;
    created_at: string;
  }[];
}

// Per-WABA operational report. Three sections because they fail independently:
// sends is our side or the customer's quality rating, webhooks is Meta's side
// or our worker, connection is the credential.
export interface WabaHealth {
  waba_id: number;
  meta_waba_id: string;
  workspace: { id: number; name: string };
  window_hours: number;
  healthy: boolean;
  warnings: string[];
  sends: {
    total: number;
    sent: number;
    delivered: number;
    read: number;
    failed: number;
    // null, not 0 — no sends is not a 0% failure rate.
    failure_rate: number | null;
  };
  webhooks: {
    received: number;
    unprocessed: number;
    measured: number;
    lag_p50: number | null;
    lag_p95: number | null;
    lag_max: number | null;
  };
  connection: {
    status: string;
    since: string | null;
    token_verified_at: string | null;
    losses_in_window: number;
    recent_transitions: { from: string | null; to: string; reason: string | null; at: string }[];
  };
}

export type AdminNotificationKind = "template_pending" | "workspace_created" | "user_joined";

export interface AdminNotification {
  kind: AdminNotificationKind;
  at: string;
  workspace?: { id: number; name: string };
  template?: { id: number; name: string; category: string };
  user?: { id: number; name: string; email: string };
}

export interface AdminNotificationsIndex {
  notifications: AdminNotification[];
  pending_templates: number;
}

export interface AdminAuditLogRow {
  id: number;
  action: string;
  admin: { name: string; email: string };
  target_type: string | null;
  target_id: number | null;
  metadata: Record<string, unknown>;
  ip: string | null;
  created_at: string;
}

export interface AdminAuditLogsIndex {
  audit_logs: AdminAuditLogRow[];
  page: number;
  per_page: number;
  total: number;
}

export interface AdminWorkspaceDetail {
  id: number;
  name: string;
  live: boolean;
  mode: string;
  force_mock: boolean;
  quality_rating: QualityRating;
  suspended: boolean;
  suspended_at: string | null;
  created_at: string;
  connection: {
    phone_number_id: string | null;
    waba_id: string | null;
    business_phone_number: string | null;
    token_verified_at: string | null;
  };
  users: { id: number; name: string; email: string; role: string }[];
  volume: { contacts: number; campaigns: number; messages: number };
}
