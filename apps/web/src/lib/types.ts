// Types mirror the Rails API's JSON (snake_case, v1 namespace).

export type OptInStatus = "opted_in" | "opted_out" | "unknown";

export interface Contact {
  id: number;
  name: string;
  wa_id: string; // E.164 digits without '+'
  tags: string[];
  opt_in_status: OptInStatus;
  opted_in_at: string | null;
  opt_in_source: string | null;
  last_inbound_at: string | null;
  created_at: string;
  window_open: boolean;
}

export interface ConsentEvent {
  id: number;
  event: "opted_in" | "opted_out";
  source: string | null;
  created_at: string;
}

export interface ContactMessagePreview {
  id: number;
  direction: "outbound" | "inbound";
  body: string;
  status: string;
  created_at: string;
}

export interface ContactDetail extends Contact {
  consent_events: ConsentEvent[];
  recent_messages: ContactMessagePreview[];
}

export interface Segment {
  id: number;
  name: string;
  status: "all" | OptInStatus;
  window_only: boolean;
  tags_include: string[];
  tags_exclude: string[];
  created_at: string;
}

export type TemplateCategory = "MARKETING" | "UTILITY" | "AUTHENTICATION";
export type TemplateStatus = "draft" | "pending" | "approved" | "rejected" | "paused";

export type HeaderType = "none" | "text" | "image" | "video" | "document";

export interface TemplateButton {
  type: "quick_reply" | "url" | "phone";
  text: string;
  url?: string;
  phone?: string;
}

export interface Template {
  id: number;
  name: string;
  language: string;
  category: TemplateCategory;
  status: TemplateStatus;
  header_type: HeaderType;
  header_text: string | null;
  footer_text: string | null;
  body: string;
  variables: string[];
  sample_values: string[];
  buttons: TemplateButton[];
  quality_rating: "GREEN" | "YELLOW" | "RED" | "UNKNOWN";
  rejected_reason: string | null;
  meta_template_id: string | null;
  created_at: string;
}

export interface LibraryTemplate {
  key: string;
  title: string;
  use_case: string;
  category: TemplateCategory;
  header_type: HeaderType;
  header_text: string | null;
  footer_text: string | null;
  body: string;
  variables: string[];
  sample_values: string[];
  buttons: TemplateButton[];
}

export type CampaignStatus = "draft" | "scheduled" | "sending" | "paused" | "completed" | "failed" | "canceled";

export interface CampaignCounts {
  total: number;
  sent: number;
  delivered: number;
  read: number;
  failed: number;
  replied: number;
}

export interface Campaign {
  id: number;
  name: string;
  message_template_id: number;
  audience_tag: string | null;
  audience_tags: string[];
  exclude_tags: string[];
  variable_values: string[];
  status: CampaignStatus;
  scheduled_at: string | null;
  estimated_cost_cents: number;
  template_category: string | null;
  created_at: string;
  started_at: string | null;
  completed_at: string | null;
  counts: CampaignCounts;
}

export interface CampaignEstimate {
  audience_count: number;
  sample: string[];
  estimated_cost_cents: number;
  template_category: TemplateCategory | null;
}

export type MessageStatus = "queued" | "sent" | "delivered" | "read" | "failed";

export type MessageActor = "agent" | "contact";

export interface MessageReaction {
  id: number;
  emoji: string;
  actor: MessageActor;
  user_id: number | null;
  by: string | null;
  created_at: string;
}

export interface Message {
  id: number;
  wa_message_id: string | null;
  campaign_id: number | null;
  contact_id: number;
  direction: "outbound" | "inbound";
  body: string;
  status: MessageStatus;
  error_message: string | null;
  automated: boolean;
  created_at: string;
  reactions: MessageReaction[];
}

export interface AutoReplyRule {
  keywords: string[];
  reply: string;
}

export interface Summary {
  contacts: number;
  opted_in: number;
  open_windows: number;
  campaigns: number;
  sent: number;
  delivered: number;
  read: number;
  failed: number;
  replies: number;
  auto_replies: number;
  approved_templates: number;
  spend_cents: number;
  inbox: { open: number; unassigned: number; resolved_today: number };
  needs_attention: { id: number; contact_id: number; name: string; snippet: string | null; at: string | null; unread: number }[];
  /** "unowned" = conversations nobody has claimed; "yours" = your own open threads, on a private inbox. */
  needs_attention_kind: "unowned" | "yours";
  daily_activity: { date: string; label: string; count: number }[];
  /** Derived from the lines; "UNKNOWN" when no registered line has been rated yet. */
  quality_rating: "GREEN" | "YELLOW" | "RED" | "UNKNOWN";
  mode: "mock" | "live";
  recent_campaigns: Pick<Campaign, "id" | "name" | "status" | "created_at" | "counts">[];
}

/** How far the workspace got through connecting — NOT which transport sends. */
export type ConnectionState =
  | "not_connected"
  | "connecting"
  | "connected"
  | "connection_lost"
  | "disconnected";

/**
 * One WhatsApp line, exactly as Connections::LineSerializer renders it — the
 * same shape whether it arrives on the connection card or in the numbers list,
 * so the two can't describe the same line differently.
 *
 * The lifecycle is three separate facts, never one status:
 * `code_verification_status` is Meta's verdict on who owns the number,
 * `registered` is the Cloud API attachment that actually lets it send, and
 * `meta_status` is Meta's own view of the number. A line can be verified,
 * named and quality-rated and still send nothing until it is registered.
 */
export interface WhatsappLine {
  id: number;
  label: string;
  display_phone_number: string | null;
  display_name: string | null;
  meta_phone_number_id: string | null;
  purpose: PhoneNumberPurpose;
  default_line: boolean;

  quality_rating: "GREEN" | "YELLOW" | "RED" | null;
  meta_status: string | null;

  code_verification_status: string | null;
  verification_requested_at: string | null;
  verification_code_method: "SMS" | "VOICE" | null;
  registered_at: string | null;
  /** Synced from Meta but not registered on the Cloud API = visible and unable to send. */
  registered: boolean;
  /** Retired: deregistered at Meta, but it keeps its threads and its history. */
  deactivated_at: string | null;
}

/** The connection card lists lines with nothing added. */
export type ConnectionLine = WhatsappLine;

/** GET /v1/connection — also merged into GET /v1/settings so the two agree. */
export interface Connection {
  connection_state: ConnectionState;
  connection_status: ConnectionState;
  needs_onboarding: boolean;
  token_source: "manual" | "embedded_signup";
  connected_at: string | null;
  /** Null means it never dropped — the common, quiet case. */
  reconnected_at: string | null;
  /** Set only by a deliberate disconnect, so the UI can say "you turned this off". */
  disconnected_at: string | null;
  connection_error: string | null;
  token_verified_at: string | null;

  meta_business_id: string;
  meta_business_name: string;
  account_review_status: string;
  waba_id: string;
  business_phone_number: string;

  /** Meta's verification of the BUSINESS — a different axis from account_review_status. */
  business_verification_status: string;
  business_verification_label: string;
  /** Meta is waiting on the customer, not the other way round. */
  business_verification_action_required: boolean;

  /** null until Meta has actually told us — never a guessed default. */
  messaging_tier: string | null;
  messaging_tier_label: string | null;
  max_phone_numbers: number | null;

  /** Derived: worst rating across registered lines, so it can't contradict the line table. */
  quality_rating: "GREEN" | "YELLOW" | "RED" | "UNKNOWN";

  mode: "mock" | "live";
  force_mock: boolean;
  /** Connected, but to a fabricated WhatsApp Business Account — never offer "go live". */
  simulated: boolean;
  has_token: boolean;
  connection_source: "workspace" | "environment" | "none";

  /** Exactly one of these is true on any given server. */
  embedded_signup_available: boolean;
  simulated_signup_available: boolean;

  phone_numbers: ConnectionLine[];
}

export interface Settings extends Connection {
  phone_number_id: string;
  auto_reply_enabled: boolean;
  business_profile: string;
  auto_reply_rules: AutoReplyRule[];
  ai_configured: boolean;
}

/** Result of POST /v1/connection/verify against the WhatsApp Business Platform. */
export interface ConnectionResult {
  ok: boolean;
  phone?: string;
  name?: string;
  quality_rating?: string;
  detail?: string;
  token_expired?: boolean;
}

export type ConversationStatus = "open" | "pending" | "snoozed" | "resolved";

export interface Assignee {
  id: number;
  name: string;
}

export type UserRole = "owner" | "member";

export interface Account {
  id: number;
  name: string;
  email: string;
  role: UserRole;
}

/**
 * "shared" = one team inbox, every member sees every conversation.
 * "private" = a member sees only the threads assigned to them; the owner still
 * sees all of them. The workspace has one WhatsApp number either way, so the
 * customer always sees a single chat — this splits visibility, not the thread.
 */
export type InboxVisibility = "shared" | "private";

export interface WorkspaceInfo {
  id: number;
  name: string;
  mode: "mock" | "live";
  inbox_visibility: InboxVisibility;
  created_at: string;
  member_count: number;
}

export interface TeamMember {
  id: number;
  name: string;
  email: string;
  role: UserRole;
  is_you: boolean;
  joined_at: string;
}

export interface PendingInvite {
  id: number;
  email: string;
  role: UserRole;
  token: string;
  invited_by: string | null;
  expires_at: string;
  /** When the invite email was last handed to the mailer. Null = never emailed. */
  last_emailed_at: string | null;
  created_at: string;
}

export type NotificationKind = "campaign_completed" | "member_joined" | "inbound_message" | "system";

export interface AppNotification {
  id: number;
  kind: NotificationKind;
  title: string;
  body: string | null;
  link: string | null;
  read: boolean;
  created_at: string;
}

export interface NotificationsResponse {
  items: AppNotification[];
  unread_count: number;
}

export interface InvitePreview {
  valid: boolean;
  reason?: string;
  email?: string;
  role?: UserRole;
  workspace_name?: string;
  invited_by?: string | null;
}

/**
 * What a WhatsApp line is for. "shared" = the team inbox; "personal" = every
 * conversation on the line auto-assigns to one member; "campaign" = marketing
 * sends leave from it so conversational lines keep their quality rating.
 */
export type PhoneNumberPurpose = "shared" | "personal" | "campaign";

/** GET /v1/phone_numbers — the shared line shape plus what only this list knows. */
export interface PhoneNumber extends WhatsappLine {
  assigned_user: Assignee | null;
  thread_count: number;
  created_at: string;
}

export interface PhoneNumbersResponse {
  phone_numbers: PhoneNumber[];
  campaign_phone_number_id: number | null;
}

/**
 * The profile a customer sees when they tap the business name in a WhatsApp
 * chat. Meta scopes it to the PHONE NUMBER, so every line carries its own —
 * GET/PATCH /v1/phone_numbers/:id/profile, both owner-only.
 *
 * NOT `Settings["business_profile"]`. That one is free text the owner writes
 * for the AI responder, it never leaves Sandesh, and Meta never sees it. The
 * names collide; the two are unrelated.
 *
 * Every field is optional because Meta returns only what is set. Values are
 * never validated here: Meta owns the limits and the `vertical` vocabulary,
 * both of which move, and a stale local copy of either would reject profiles
 * Meta would have accepted.
 */
export interface LineBusinessProfile {
  about?: string | null;
  address?: string | null;
  description?: string | null;
  email?: string | null;
  websites?: string[] | null;
  /** Meta's business-category enum, e.g. "RETAIL". The vocabulary changes. */
  vertical?: string | null;
  /** Read-only: setting the picture needs Meta's resumable-upload flow. */
  profile_picture_url?: string | null;
}

/** Both the read and the write return the profile Meta actually holds. */
export interface LineBusinessProfileResponse {
  profile: LineBusinessProfile;
}

/** How Meta delivers the verification code to the line. */
export type VerificationCodeMethod = "SMS" | "VOICE";

/**
 * POST /v1/phone_numbers/:id/request_code and .../verify_code.
 *
 * Both return the whole line, and so does the 422 — a failed step usually still
 * moved state (a code went out, or verification landed and only registration
 * failed), so the flow redraws from this payload rather than from what it
 * believed the line was a moment ago.
 */
export interface PhoneNumberVerification extends PhoneNumber {
  /** A simulated WhatsApp Business Account: nothing reaches a real phone. */
  simulated: boolean;
}

/** The line a conversation lives on — every row and detail carries it. */
export interface ConversationLine {
  id: number;
  label: string;
  purpose: PhoneNumberPurpose;
}

export interface Conversation {
  id: number;
  contact_id: number;
  name: string;
  wa_id: string;
  status: ConversationStatus;
  assigned_user: Assignee | null;
  opt_in_status: OptInStatus;
  window_open: boolean;
  unread_count: number;
  last_message_at: string | null;
  last_message: string | null;
  last_direction: "inbound" | "outbound" | null;
  phone_number: ConversationLine;
}

export interface ConversationCounts {
  all: number;
  mine: number;
  unassigned: number;
  open: number;
  resolved: number;
}

export interface ContactContext {
  id: number;
  name: string;
  wa_id: string;
  tags: string[];
  opt_in_status: OptInStatus;
  opt_in_source: string | null;
  opted_in_at: string | null;
  last_inbound_at: string | null;
  window_open: boolean;
  message_count: number;
  first_seen: string;
}

export interface ConversationNote {
  id: number;
  body: string;
  created_at: string;
  author: string;
}

export interface CannedReply {
  id: number;
  shortcut: string;
  title: string;
  body: string;
}
