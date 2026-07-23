"use client";

import { EmptyState, PageHeader } from "@/components/ui";

// Placeholder until the wallet ships (integer minor units, double-entry ledger —
// see CLAUDE.md). No fake numbers: an honest empty state beats an invented one.
export default function AdminBillingPage() {
  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Payments & billing"
        subtitle="Tenant wallets, message spend and invoices across the platform."
      />
      <EmptyState
        title="Billing hasn't shipped yet"
        description="The wallet and ledger land in a later phase. Once live, per-tenant balances, top-ups and message spend will be managed from here."
      />
    </div>
  );
}
