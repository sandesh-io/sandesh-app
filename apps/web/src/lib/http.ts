// Shared transport for both API clients (tenant `api.ts`, operator `admin-api.ts`).
//
// Everything an ApiError says ends up in front of a customer — the toasts and
// error states render `e.message` verbatim — so the copy here is production
// copy: what happened and what to do about it, never how the box is wired.
// Local-dev hints are appended only in a development build.

const API_URL = process.env.NEXT_PUBLIC_API_URL ?? "http://localhost:3451";
const IS_DEV = process.env.NODE_ENV === "development";

/** A request that hasn't answered by now is not going to. */
export const REQUEST_TIMEOUT_MS = 20_000;

/** One retry, only for requests that are safe to repeat. */
const RETRY_DELAY_MS = 400;

/**
 * Why the request failed, for callers that need to branch (offer a Retry
 * button, hold a draft, stay quiet while offline) rather than only print.
 *
 * - `offline`  — the browser says there is no network at all
 * - `timeout`  — we gave up waiting; the request may still have landed
 * - `network`  — DNS/TLS/refused/CORS: no response ever arrived
 * - `server`   — the API answered 5xx
 * - `http`     — the API answered a 4xx we're passing through
 */
export type ApiErrorCode = "offline" | "timeout" | "network" | "server" | "http";

export class ApiError extends Error {
  /** HTTP status, or 0 when no response ever arrived. */
  status: number;
  code: ApiErrorCode;
  /** Safe to repeat the same request verbatim — transport fault, not a rejection. */
  retryable: boolean;
  /**
   * The decoded error response, kept whole. Some endpoints ship the affected
   * record alongside the message because the failure still moved state — number
   * verification is the clearest case: a request that errors may already have
   * sent a code, or have verified the line and failed only at registration. The
   * caller redraws from this instead of assuming nothing changed.
   */
  body: unknown;

  constructor(
    message: string,
    status: number,
    opts: { code?: ApiErrorCode; body?: unknown; retryable?: boolean } = {},
  ) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = opts.code ?? (status === 0 ? "network" : status >= 500 ? "server" : "http");
    this.body = opts.body ?? null;
    this.retryable = opts.retryable ?? (this.code !== "http");
  }
}

/**
 * The transport-failure copy, exported because it is also matched on: page
 * state stores `e.message` (a string), so `describeError` recovers the failure
 * kind from the text when the ApiError itself didn't survive. Producing these
 * strings in exactly one place is what keeps that honest — change the copy here
 * and the matching moves with it.
 */
export const OFFLINE_MESSAGE = "You're offline. Reconnect, then try again.";
export const CONNECTION_MESSAGE = "We couldn't connect to the service right now. Please try again in a moment.";
export const TIMEOUT_MESSAGE = "The service is taking too long to respond. Please try again in a moment.";
export const SERVER_MESSAGE = "Something went wrong on our side. Please try again in a moment.";

/**
 * Developers get the wiring detail in the console; the user gets the sentence.
 * Never put "is it running on :3451" in front of a customer.
 */
function logTransportFailure(path: string, kind: string, cause: unknown): void {
  if (IS_DEV) console.warn(`[api] ${kind} on ${API_URL}${path}`, cause);
}

function isOffline(): boolean {
  return typeof navigator !== "undefined" && navigator.onLine === false;
}

/** Turn a thrown fetch into the error the user should read. */
function transportError(path: string, cause: unknown, timedOut: boolean): ApiError {
  setConnectivity("unreachable");
  if (timedOut) {
    logTransportFailure(path, "timeout", cause);
    return new ApiError(TIMEOUT_MESSAGE, 0, { code: "timeout" });
  }
  if (isOffline()) {
    return new ApiError(OFFLINE_MESSAGE, 0, { code: "offline" });
  }
  logTransportFailure(path, "unreachable", cause);
  return new ApiError(CONNECTION_MESSAGE, 0, { code: "network", body: cause ?? null });
}

/** Fallback copy when the API returns a status with no `error` body of its own. */
function messageForStatus(status: number): string {
  if (status === 408) return "The request timed out. Try again.";
  if (status === 409) return "That changed somewhere else while you were working. Reload and try again.";
  if (status === 413) return "That's too large to upload.";
  if (status === 429) return "Too many requests. Wait a moment and try again.";
  if (status === 502 || status === 503 || status === 504) {
    return "The service is temporarily unavailable. Please try again in a moment.";
  }
  if (status >= 500) return SERVER_MESSAGE;
  if (status === 401) return "Sign in to continue.";
  if (status === 404) return "That's not here anymore.";
  if (status === 403) return "You don't have access to that.";
  return "That request couldn't be completed.";
}

function isRetryableStatus(status: number): boolean {
  return status === 429 || status === 502 || status === 503 || status === 504;
}

/** Only requests without side effects get repeated automatically. */
function isSafeMethod(method: string): boolean {
  const m = method.toUpperCase();
  return m === "GET" || m === "HEAD";
}

function timeoutSignal(ms: number, caller?: AbortSignal | null): AbortSignal {
  const timeout = AbortSignal.timeout(ms);
  if (!caller) return timeout;
  // AbortSignal.any is what keeps a caller's own cancellation working alongside
  // the deadline; without it the deadline would silently win.
  return typeof AbortSignal.any === "function" ? AbortSignal.any([caller, timeout]) : caller;
}

// --- Connectivity ------------------------------------------------------------

/**
 * Whether the last request reached the API at all. Chrome that normally hides
 * itself (the onboarding gate) subscribes to this so an outage never leaves
 * someone on a screen with no way out — no nav, no sign-out, no reload button.
 */
export type Connectivity = "online" | "unreachable";

let connectivity: Connectivity = "online";
const connectivityListeners = new Set<() => void>();

function setConnectivity(next: Connectivity): void {
  if (next === connectivity) return;
  connectivity = next;
  connectivityListeners.forEach((fn) => fn());
}

export function getConnectivity(): Connectivity {
  return connectivity;
}

/** Server render has no failed request behind it — always start optimistic. */
export function getServerConnectivity(): Connectivity {
  return "online";
}

export function subscribeConnectivity(fn: () => void): () => void {
  connectivityListeners.add(fn);
  return () => connectivityListeners.delete(fn);
}

// --- What the user is shown --------------------------------------------------

export interface ErrorDescription {
  title: string;
  description: string;
  /** Whether repeating the same request stands a chance — drives the Try again button. */
  retryable: boolean;
  code: ApiErrorCode;
}

const TITLES: Record<ApiErrorCode, string> = {
  offline: "You're offline",
  network: "Unable to connect to Sandesh",
  timeout: "Sandesh isn't responding",
  server: "Sandesh hit a problem",
  http: "Something went wrong",
};

/** Recover the failure kind from a message string when the ApiError is gone. */
function codeForMessage(message: string): ApiErrorCode | null {
  if (message.startsWith(OFFLINE_MESSAGE)) return "offline";
  if (message.startsWith(CONNECTION_MESSAGE)) return "network";
  if (message.startsWith(TIMEOUT_MESSAGE)) return "timeout";
  if (message.startsWith(SERVER_MESSAGE)) return "server";
  return null;
}

/**
 * Split any thrown value — an ApiError, a plain Error, or the `e.message`
 * string a page kept in state — into the heading and body an error card shows.
 */
export function describeError(input: unknown, fallback = "Please try again."): ErrorDescription {
  if (input instanceof ApiError) {
    return {
      title: TITLES[input.code],
      description: input.message,
      retryable: input.retryable,
      code: input.code,
    };
  }
  const message = input instanceof Error ? input.message : typeof input === "string" ? input : "";
  const code = message ? codeForMessage(message) : null;
  return {
    title: TITLES[code ?? "http"],
    description: message || fallback,
    retryable: code !== null,
    code: code ?? "http",
  };
}

export interface RequestOptions {
  init?: RequestInit;
  token: string | null;
  /** Called on a 401 that isn't the sign-in call itself; return true if it handled the redirect. */
  onUnauthorized?: () => boolean;
  unauthorizedMessage: string;
  timeoutMs?: number;
}

export async function request<T>(path: string, opts: RequestOptions): Promise<T> {
  const { init, token, onUnauthorized, unauthorizedMessage } = opts;
  const timeoutMs = opts.timeoutMs ?? REQUEST_TIMEOUT_MS;
  const callerSignal = init?.signal ?? null;
  const canRetry = isSafeMethod(init?.method ?? "GET");

  let attempt = 0;
  for (;;) {
    let res: Response;
    try {
      res = await fetch(`${API_URL}${path}`, {
        ...init,
        signal: timeoutSignal(timeoutMs, callerSignal),
        headers: {
          "Content-Type": "application/json",
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
          ...init?.headers,
        },
      });
    } catch (cause) {
      // A caller who aborted deliberately gets their own abort back, not an
      // error message — the component that cancelled is already gone.
      if (callerSignal?.aborted) throw cause;
      const timedOut = cause instanceof DOMException && cause.name === "TimeoutError";
      if (canRetry && attempt === 0 && !timedOut && !isOffline()) {
        attempt++;
        await new Promise((r) => setTimeout(r, RETRY_DELAY_MS));
        continue;
      }
      throw transportError(path, cause, timedOut);
    }

    // A response of any status means the API answered — the box is up.
    setConnectivity("online");

    if (res.status === 401 && !path.startsWith("/v1/auth/") && !path.startsWith("/admin/auth/")) {
      if (onUnauthorized?.()) throw new ApiError(unauthorizedMessage, 401, { code: "http" });
    }

    if (canRetry && attempt === 0 && isRetryableStatus(res.status)) {
      attempt++;
      await new Promise((r) => setTimeout(r, RETRY_DELAY_MS));
      continue;
    }

    // 204s and proxy-generated HTML error pages both parse to nothing.
    const json = await res.json().catch(() => ({}));
    if (!res.ok) {
      const message = typeof json?.error === "string" ? json.error : messageForStatus(res.status);
      throw new ApiError(message, res.status, {
        body: json,
        retryable: isRetryableStatus(res.status) || res.status >= 500,
      });
    }
    return json as T;
  }
}
