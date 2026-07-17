"use client";

import { useCallback, useEffect, useState } from "react";
import { api } from "@/lib/api";
import { Badge, Button, Card, ErrorRetry, Field, PageHeader, PageSkeleton, TextArea, TextInput } from "@/components/ui";
import { AutoReplyRule, Settings } from "@/lib/types";

interface ConnectionResult {
  ok: boolean;
  phone?: string;
  name?: string;
  quality_rating?: string;
  detail?: string;
  token_expired?: boolean;
}

export default function SettingsPage() {
  const [settings, setSettings] = useState<Settings | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [testing, setTesting] = useState(false);
  const [testResult, setTestResult] = useState<ConnectionResult | null>(null);

  // auto-reply form
  const [arEnabled, setArEnabled] = useState(false);
  const [profile, setProfile] = useState("");
  const [rules, setRules] = useState<AutoReplyRule[]>([]);
  const [saving, setSaving] = useState(false);
  const [saveMsg, setSaveMsg] = useState<string | null>(null);

  async function saveAutoReply() {
    setSaving(true);
    setSaveMsg(null);
    try {
      const updated = await api<Settings>("/v1/settings", {
        method: "PATCH",
        body: JSON.stringify({
          auto_reply_enabled: arEnabled,
          business_profile: profile,
          auto_reply_rules: rules,
        }),
      });
      setSettings(updated);
      setRules(updated.auto_reply_rules);
      setSaveMsg("Saved.");
    } catch (e) {
      setSaveMsg(e instanceof Error ? e.message : "Save failed.");
    } finally {
      setSaving(false);
    }
  }

  async function testConnection() {
    setTesting(true);
    setTestResult(null);
    try {
      setTestResult(await api<ConnectionResult>("/v1/connection/verify", { method: "POST" }));
    } catch (e) {
      setTestResult({ ok: false, detail: e instanceof Error ? e.message : "Test failed." });
    } finally {
      setTesting(false);
    }
  }

  const load = useCallback(() => {
    setError(null);
    api<Settings>("/v1/settings")
      .then((s) => {
        setSettings(s);
        setArEnabled(s.auto_reply_enabled);
        setProfile(s.business_profile);
        setRules(s.auto_reply_rules);
      })
      .catch((e) => setError(e.message));
  }, []);

  useEffect(load, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!settings) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <PageHeader title="Settings" subtitle="Connection to the WhatsApp Business Platform (Meta Cloud API)." />

      <div className="grid gap-6 lg:grid-cols-2">
        <Card>
          <div className="mb-4 flex items-center justify-between">
            <h2 className="text-lg text-ink">Connection</h2>
            {settings.mode === "live" ? (
              <Badge variant="success">● Live</Badge>
            ) : (
              <Badge variant="warning">● Mock mode</Badge>
            )}
          </div>
          <dl className="space-y-4 text-sm">
            <div className="flex items-center justify-between gap-4">
              <dt className="text-ink-secondary">Phone number ID</dt>
              <dd className="tabular font-mono text-xs font-medium">{settings.phone_number_id || "—"}</dd>
            </div>
            <div className="flex items-center justify-between gap-4">
              <dt className="text-ink-secondary">WABA ID</dt>
              <dd className="tabular font-mono text-xs font-medium">{settings.waba_id || "—"}</dd>
            </div>
            <div className="flex items-center justify-between gap-4">
              <dt className="text-ink-secondary">Access token</dt>
              <dd>{settings.has_token ? <Badge variant="success">Configured</Badge> : <Badge variant="default">Not set</Badge>}</dd>
            </div>
            <div className="flex items-center justify-between gap-4">
              <dt className="text-ink-secondary">Quality rating</dt>
              <dd>
                <Badge variant={settings.quality_rating === "GREEN" ? "success" : settings.quality_rating === "YELLOW" ? "warning" : "danger"}>
                  ● {settings.quality_rating}
                </Badge>
              </dd>
            </div>
            <div className="flex items-center justify-between gap-4">
              <dt className="text-ink-secondary">Messaging limit</dt>
              <dd className="font-medium">{settings.messaging_tier}</dd>
            </div>
          </dl>

          <div className="mt-6 border-t border-line pt-4">
            <Button onClick={testConnection} loading={testing}>Test connection</Button>
            {testResult && (
              <div className={`mt-3 rounded-2xl px-3 py-2 text-sm ${testResult.ok ? "bg-success-soft text-success" : "bg-warning-soft text-warning"}`} role="status">
                {testResult.ok ? (
                  <>Connected — {testResult.name} ({testResult.phone}), quality {testResult.quality_rating}</>
                ) : (
                  <>
                    {testResult.detail}
                    {testResult.token_expired && <span className="mt-1 block text-xs">Token expired — grab a fresh one from Meta's API Setup page, update apps/api/.env, restart the API.</span>}
                  </>
                )}
              </div>
            )}
          </div>
        </Card>

        <Card>
          <h2 className="mb-4 text-lg text-ink">Go live in four steps</h2>
          <ol className="list-decimal space-y-3 pl-5 text-sm leading-relaxed text-ink-secondary">
            <li>
              Create a Meta app at <span className="font-medium text-ink">developers.facebook.com</span> and add the
              WhatsApp product — you get a <span className="font-medium text-ink">free test number</span> that can message
              5 verified numbers immediately.
            </li>
            <li>
              Copy the access token, phone number ID and WABA ID into{" "}
              <code className="rounded-md bg-subtle px-1.5 py-0.5 font-mono text-xs">apps/api/.env</code>{" "}
              (see <code className="rounded-md bg-subtle px-1.5 py-0.5 font-mono text-xs">.env.example</code>), restart the API.
            </li>
            <li>
              Point the app&apos;s webhook to <code className="rounded-md bg-subtle px-1.5 py-0.5 font-mono text-xs">/webhooks/whatsapp</code> on
              the API via an ngrok tunnel, using your verify token — delivery receipts and replies start flowing.
            </li>
            <li>
              For production: verify the business in Business Manager, register a real number, and submit real
              templates for review.
            </li>
          </ol>
          <p className="mt-5 border-t border-line pt-4 text-xs leading-relaxed text-ink-muted">
            Mock mode simulates sends, delivery receipts, reads, and replies through the exact same code paths —
            everything here works identically once live credentials are in place.
          </p>
        </Card>

        <Card className="lg:col-span-2">
          <div className="mb-1 flex items-center justify-between">
            <h2 className="text-lg text-ink">Auto-reply</h2>
            <div className="flex items-center gap-3">
              {settings.ai_configured ? (
                <Badge variant="success">AI connected</Badge>
              ) : (
                <Badge variant="default">Rules only — no AI key</Badge>
              )}
              <label className="flex min-h-[44px] cursor-pointer items-center gap-2 text-sm text-ink">
                <input
                  type="checkbox"
                  checked={arEnabled}
                  onChange={(e) => setArEnabled(e.target.checked)}
                  className="size-4 accent-[var(--pink)]"
                />
                Enabled
              </label>
            </div>
          </div>
          <p className="mb-5 text-sm text-ink-muted">
            Replies to incoming customer messages automatically — in the customer&apos;s own language (Nepali,
            romanized, or English). Keyword rules answer first; the AI handles the rest using your business
            profile, and hands anything it can&apos;t answer to you. Replies inside the 24-hour window cost nothing.
          </p>

          <div className="grid gap-6 lg:grid-cols-2">
            <Field
              label="Business profile — what the bot knows"
              hint="Products, prices, delivery, opening hours, policies. The bot answers ONLY from this — it never invents details."
            >
              <TextArea
                value={profile}
                onChange={(e) => setProfile(e.target.value)}
                placeholder={"We sell handmade pashmina shawls.\nPrices: small $49, large $79.\nFree delivery in Sydney metro, 2-3 days.\nOpen Mon-Sat 9-6."}
                className="min-h-[160px]"
              />
            </Field>

            <div>
              <p className="mb-1.5 text-sm font-medium text-ink">Keyword rules (answered instantly, no AI)</p>
              <div className="space-y-2">
                {rules.map((r, i) => (
                  <div key={i} className="flex flex-wrap items-center gap-2">
                    <TextInput
                      value={r.keywords.join(", ")}
                      onChange={(e) =>
                        setRules((rs) => rs.map((x, j) => (j === i ? { ...x, keywords: e.target.value.split(",").map((k) => k.trim()) } : x)))
                      }
                      placeholder="price, cost"
                      aria-label={`Rule ${i + 1} keywords`}
                      className="max-w-[160px]"
                    />
                    <TextInput
                      value={r.reply}
                      onChange={(e) => setRules((rs) => rs.map((x, j) => (j === i ? { ...x, reply: e.target.value } : x)))}
                      placeholder="Reply text…"
                      aria-label={`Rule ${i + 1} reply`}
                      className="flex-1"
                    />
                    <button
                      onClick={() => setRules((rs) => rs.filter((_, j) => j !== i))}
                      className="readout min-h-[32px] rounded-full px-2.5 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger"
                      aria-label={`Remove rule ${i + 1}`}
                    >
                      Remove
                    </button>
                  </div>
                ))}
                <Button variant="ghost" onClick={() => setRules((rs) => [...rs, { keywords: [], reply: "" }])}>
                  + Add rule
                </Button>
              </div>
            </div>
          </div>

          <div className="mt-5 flex items-center gap-3 border-t border-line pt-4">
            <Button variant="primary" onClick={saveAutoReply} loading={saving}>Save auto-reply settings</Button>
            {saveMsg && <span role="status" className={`text-sm ${saveMsg === "Saved." ? "text-success" : "text-danger"}`}>{saveMsg}</span>}
          </div>
        </Card>
      </div>
    </div>
  );
}
