"use client";

// Realtime inbox subscription (docs/REALTIME.md).
//
// Events are notifications, never content: the server sends ids and the page
// refetches through the ordinary authorised endpoints. So this hook's whole job
// is "tell me something changed, and tell me whether the socket is up" — the
// second part matters because the caller keeps polling as a fallback and slows
// it down while the socket is healthy.

import { useEffect, useRef, useState } from "react";
import { createConsumer, type Consumer, type Subscription } from "@rails/actioncable";
import { cableUrl, mintCableTicket, realtimeEnabled } from "@/lib/cable";

export type InboxEvent = {
  event: "message.created" | "message.status" | "conversation.updated";
  conversation_id: number;
  contact_id: number;
  phone_number_id: number;
  at: string;
  message_id?: number;
  direction?: "inbound" | "outbound";
  status?: string;
};

const FIRST_RETRY_MS = 1_000;
const MAX_RETRY_MS = 30_000;

/**
 * Action Cable's own reconnect is deliberately not used. It replays the URL it
 * was built with, and that URL holds a ticket good for one minute — every retry
 * after the first minute would be rejected forever. Instead each attempt mints
 * a fresh ticket and builds a fresh consumer.
 */
export function useInboxStream(onEvent: (event: InboxEvent) => void): { connected: boolean } {
  const [connected, setConnected] = useState(false);
  // The caller's handler is redefined on most renders; holding it in a ref keeps
  // the socket from being torn down and rebuilt behind it.
  const handler = useRef(onEvent);
  handler.current = onEvent;
  // Mirrors `connected` for the visibility listener, which is registered once
  // and would otherwise close over the first render's value forever.
  const connectedRef = useRef(false);
  connectedRef.current = connected;

  useEffect(() => {
    if (!realtimeEnabled) return;

    let stopped = false;
    let consumer: Consumer | null = null;
    let subscription: Subscription | null = null;
    let retryMs = FIRST_RETRY_MS;
    let timer: ReturnType<typeof setTimeout> | null = null;

    function teardown() {
      subscription?.unsubscribe();
      consumer?.disconnect();
      subscription = null;
      consumer = null;
    }

    function retryLater() {
      if (stopped || timer) return;
      timer = setTimeout(() => {
        timer = null;
        void open();
      }, retryMs);
      retryMs = Math.min(retryMs * 2, MAX_RETRY_MS);
    }

    async function open() {
      if (stopped) return;
      try {
        const ticket = await mintCableTicket();
        if (stopped) return;
        teardown();
        consumer = createConsumer(cableUrl(ticket));
        subscription = consumer.subscriptions.create("InboxChannel", {
          connected() {
            retryMs = FIRST_RETRY_MS;
            setConnected(true);
          },
          disconnected() {
            setConnected(false);
            teardown();
            retryLater();
          },
          // The connection rejects (bad ticket, disabled user, suspended
          // workspace) before the subscription is ever confirmed. Retrying is
          // right for the first case and harmless for the others: minting the
          // next ticket needs a live session, and api() sends an expired one
          // to /login.
          rejected() {
            setConnected(false);
            teardown();
            retryLater();
          },
          received(data: InboxEvent) {
            handler.current(data);
          },
        });
      } catch {
        // Ticket mint failed — API down, or a 401 already redirecting to login.
        setConnected(false);
        retryLater();
      }
    }

    void open();

    // A backgrounded tab has its socket dropped by the browser or by an idle
    // timeout somewhere on the path. Coming back is the moment to retry, rather
    // than waiting out the backoff the tab spent asleep accumulating.
    function onVisible() {
      if (document.visibilityState !== "visible" || connectedRef.current) return;
      retryMs = FIRST_RETRY_MS;
      if (timer) { clearTimeout(timer); timer = null; }
      void open();
    }
    document.addEventListener("visibilitychange", onVisible);

    return () => {
      stopped = true;
      if (timer) clearTimeout(timer);
      document.removeEventListener("visibilitychange", onVisible);
      teardown();
    };
  }, []);

  return { connected };
}
