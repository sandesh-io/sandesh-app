// Meta Embedded Signup (v4) — the browser half of onboarding.
//
// The customer signs in to Facebook, picks or creates their Business Portfolio
// and WhatsApp Business Account, registers a number, and grants Sandesh the
// permissions it needs. Meta then hands back two things through two separate
// channels, and BOTH are needed:
//
//   1. a one-time `code`, via the FB.login callback
//   2. the ids they chose (waba_id, phone_number_id), via a postMessage
//
// Everything here is untrusted input to the server. The backend re-derives what
// the code actually grants before it writes a single column — see
// Meta::EmbeddedSignup.
//
// The SDK is loaded on demand rather than through next/script: it is needed on
// exactly two screens, only when a Meta app is configured, and shipping Meta's
// script to every page view of every tenant is a privacy cost with no benefit.

const APP_ID = process.env.NEXT_PUBLIC_META_APP_ID ?? "";
const CONFIG_ID = process.env.NEXT_PUBLIC_META_CONFIG_ID ?? "";
const GRAPH_VERSION = process.env.NEXT_PUBLIC_META_GRAPH_VERSION ?? "v25.0";
const SDK_URL = "https://connect.facebook.net/en_US/sdk.js";

// Exact origins only. `endsWith("facebook.com")` would happily accept
// `https://evilfacebook.com` and hand an attacker's page the sign-up ids.
const TRUSTED_ORIGINS = new Set([
  "https://www.facebook.com",
  "https://web.facebook.com",
  "https://business.facebook.com",
]);

export type EmbeddedSignupResult =
  | { status: "finished"; code: string; wabaId: string; phoneNumberId: string | null }
  | { status: "cancelled"; step?: string }
  | { status: "error"; message: string };

/** Whether the real flow can run at all. When false the UI offers the simulated connection instead. */
export function embeddedSignupConfigured(): boolean {
  return APP_ID.length > 0 && CONFIG_ID.length > 0;
}

type FacebookSdk = {
  init: (options: { appId: string; cookie?: boolean; xfbml?: boolean; version: string }) => void;
  login: (
    callback: (response: { authResponse?: { code?: string } | null; status?: string }) => void,
    options: Record<string, unknown>,
  ) => void;
};

declare global {
  interface Window {
    FB?: FacebookSdk;
    fbAsyncInit?: () => void;
  }
}

let sdkPromise: Promise<FacebookSdk> | null = null;

function loadSdk(): Promise<FacebookSdk> {
  if (sdkPromise) return sdkPromise;

  sdkPromise = new Promise<FacebookSdk>((resolve, reject) => {
    if (window.FB) {
      resolve(window.FB);
      return;
    }
    window.fbAsyncInit = () => {
      window.FB?.init({ appId: APP_ID, cookie: true, xfbml: false, version: GRAPH_VERSION });
      if (window.FB) resolve(window.FB);
      else reject(new Error("Facebook SDK loaded without initialising."));
    };
    const script = document.createElement("script");
    script.src = SDK_URL;
    script.async = true;
    script.crossOrigin = "anonymous";
    // A blocked SDK is the common failure here (ad blockers, corporate proxies,
    // strict browsers), and it must read as an explanation rather than a
    // button that silently does nothing.
    script.onerror = () => {
      sdkPromise = null;
      reject(new Error("Couldn't load Meta's sign-up script — check your ad blocker or network and try again."));
    };
    document.body.appendChild(script);
  });

  return sdkPromise;
}

/**
 * Runs Embedded Signup and resolves once Meta has delivered both halves.
 * Never rejects for a user action — a cancelled sign-up is a result, not an error.
 */
export function launchEmbeddedSignup(): Promise<EmbeddedSignupResult> {
  if (!embeddedSignupConfigured()) {
    return Promise.resolve({ status: "error", message: "WhatsApp sign-up isn't configured on this server." });
  }

  return new Promise<EmbeddedSignupResult>((resolve) => {
    let code: string | null = null;
    let wabaId: string | null = null;
    let phoneNumberId: string | null = null;
    let settled = false;

    function finish(result: EmbeddedSignupResult) {
      if (settled) return;
      settled = true;
      window.removeEventListener("message", onMessage);
      resolve(result);
    }

    // The two channels race: the popup's postMessage usually lands first, but
    // the login callback can beat it. Only settle once both halves are in.
    function settleIfComplete() {
      if (code && wabaId) finish({ status: "finished", code, wabaId, phoneNumberId });
    }

    function onMessage(event: MessageEvent) {
      if (!TRUSTED_ORIGINS.has(event.origin)) return;

      let payload: {
        type?: string;
        event?: string;
        data?: { waba_id?: string; phone_number_id?: string; current_step?: string; error_message?: string };
      };
      try {
        payload = typeof event.data === "string" ? JSON.parse(event.data) : event.data;
      } catch {
        return; // Facebook posts plenty of non-JSON chatter on these origins.
      }
      if (payload?.type !== "WA_EMBEDDED_SIGNUP") return;

      if (payload.event === "FINISH") {
        wabaId = payload.data?.waba_id ?? null;
        phoneNumberId = payload.data?.phone_number_id ?? null;
        settleIfComplete();
      } else if (payload.event === "CANCEL") {
        finish({ status: "cancelled", step: payload.data?.current_step });
      } else if (payload.event === "ERROR") {
        finish({ status: "error", message: payload.data?.error_message ?? "Meta reported an error during sign-up." });
      }
    }

    window.addEventListener("message", onMessage);

    loadSdk()
      .then((fb) => {
        fb.login(
          (response) => {
            const returned = response?.authResponse?.code;
            if (!returned) {
              // No code and no FINISH message: the customer closed the window.
              finish({ status: "cancelled" });
              return;
            }
            code = returned;
            settleIfComplete();
            // A code with no ids means Meta closed the popup before sending the
            // session info — retrying is the only fix, so say so rather than
            // hanging on a spinner forever.
            window.setTimeout(() => {
              if (!settled) {
                finish({
                  status: "error",
                  message: "Meta didn't say which WhatsApp account was connected. Please run the connection again.",
                });
              }
            }, 3000);
          },
          {
            config_id: CONFIG_ID,
            response_type: "code",
            override_default_response_type: true,
            extras: { setup: {}, featureType: "", sessionInfoVersion: "3" },
          },
        );
      })
      .catch((e: unknown) => finish({ status: "error", message: e instanceof Error ? e.message : "Couldn't start sign-up." }));
  });
}
