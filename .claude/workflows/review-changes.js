export const meta = {
  name: 'sandesh-review',
  description: 'Agent-team review of the working diff: rails + compliance + frontend in parallel, findings adversarially verified',
  whenToUse: 'Before merging any nontrivial Sandesh change; run when asked for a full/team review.',
  phases: [
    { title: 'Review', detail: 'three specialist reviewers in parallel over the diff' },
    { title: 'Verify', detail: 'each finding adversarially checked before reporting' },
  ],
}

const FINDINGS = {
  type: 'object',
  required: ['findings'],
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        required: ['file', 'severity', 'summary', 'failure_scenario'],
        properties: {
          file: { type: 'string' },
          line: { type: 'integer' },
          severity: { enum: ['P0', 'P1', 'P2'] },
          summary: { type: 'string' },
          failure_scenario: { type: 'string' },
        },
      },
    },
  },
}

const VERDICT = {
  type: 'object',
  required: ['real', 'reason'],
  properties: { real: { type: 'boolean' }, reason: { type: 'string' } },
}

const REVIEWERS = [
  { key: 'rails', agentType: 'rails-reviewer', prompt: 'Review the current git diff of apps/api (run `git diff` and `git diff --staged` from the repo root). Apply your full checklist. Return findings as structured output.' },
  { key: 'compliance', agentType: 'wa-compliance', prompt: 'Audit the current git diff (run `git diff` mentally over files you Read; use git status to find changed files) against WhatsApp policy and AU/UK marketing law. Return findings as structured output.' },
  { key: 'frontend', agentType: 'frontend-builder', prompt: 'REVIEW ONLY — do not edit. Audit changed files under apps/web (git diff) against the design direction, state coverage, and accessibility bar in your instructions. Return findings as structured output.' },
]

phase('Review')
const results = await pipeline(
  REVIEWERS,
  r => agent(r.prompt, { label: `review:${r.key}`, phase: 'Review', agentType: r.agentType, schema: FINDINGS }),
  (review, r) => parallel((review?.findings ?? []).map(f => () =>
    agent(
      `Adversarially verify this ${r.key} review finding on the Sandesh repo. Read the actual code. Default to real=false unless the failure scenario genuinely occurs.\n\n${JSON.stringify(f)}`,
      { label: `verify:${f.file}`, phase: 'Verify', schema: VERDICT },
    ).then(v => ({ ...f, source: r.key, verified: v?.real === true, verify_reason: v?.reason }))
  ))
)

const confirmed = results.flat().filter(Boolean).filter(f => f.verified)
const order = { P0: 0, P1: 1, P2: 2 }
confirmed.sort((a, b) => order[a.severity] - order[b.severity])
log(`${confirmed.length} confirmed findings`)
return { confirmed }
