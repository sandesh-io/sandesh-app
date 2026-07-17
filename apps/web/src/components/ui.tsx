"use client";

import { ReactNode, ButtonHTMLAttributes, InputHTMLAttributes, SelectHTMLAttributes, TextareaHTMLAttributes } from "react";

// --- Button — pill, springy ------------------------------------------------

type ButtonVariant = "primary" | "secondary" | "ghost" | "danger";

export function Button({
  variant = "secondary",
  loading = false,
  className = "",
  children,
  disabled,
  ...rest
}: ButtonHTMLAttributes<HTMLButtonElement> & { variant?: ButtonVariant; loading?: boolean }) {
  const base =
    "springy inline-flex items-center justify-center gap-2 rounded-full px-5 py-2 text-sm font-semibold disabled:opacity-50 disabled:cursor-not-allowed min-h-[44px]";
  const styles: Record<ButtonVariant, string> = {
    primary: "bg-accent text-white hover:bg-accent-strong shadow-candy",
    secondary: "bg-card border-2 border-line-strong text-ink hover:border-accent hover:text-accent-strong",
    ghost: "text-ink-secondary hover:bg-hovered hover:text-ink",
    danger: "bg-danger text-white hover:opacity-90",
  };
  return (
    <button className={`${base} ${styles[variant]} ${className}`} disabled={disabled || loading} {...rest}>
      {loading && <Spinner />}
      {children}
    </button>
  );
}

export function Spinner() {
  return (
    <span
      aria-hidden
      className="inline-block size-4 animate-spin rounded-full border-2 border-current border-t-transparent"
    />
  );
}

// --- Card — bubble surface -------------------------------------------------

export function Card({ children, className = "" }: { children: ReactNode; className?: string }) {
  return (
    <div className={`shadow-candy rounded-3xl border border-line bg-card p-6 ${className}`}>{children}</div>
  );
}

// --- Badge — friendly pill -------------------------------------------------

type BadgeVariant = "success" | "warning" | "danger" | "info" | "default" | "accent";

const badgeStyles: Record<BadgeVariant, string> = {
  success: "bg-success-soft text-success",
  warning: "bg-warning-soft text-warning",
  danger: "bg-danger-soft text-danger",
  info: "bg-info-soft text-info",
  accent: "bg-accent-soft text-accent-strong",
  default: "bg-subtle text-ink-secondary",
};

export function Badge({ variant = "default", children }: { variant?: BadgeVariant; children: ReactNode }) {
  return (
    <span className={`readout inline-flex items-center gap-1 rounded-full px-2.5 py-1 ${badgeStyles[variant]}`}>
      {children}
    </span>
  );
}

// --- Stat bubbles ----------------------------------------------------------

export function StatStrip({ children }: { children: ReactNode }) {
  return <div className="grid grid-cols-2 gap-4 lg:grid-cols-[repeat(auto-fit,minmax(0,1fr))]">{children}</div>;
}

export function StatCard({ label, value, hint }: { label: string; value: string; hint?: string }) {
  return (
    <div className="animate-pop-in shadow-candy rounded-3xl border border-line bg-card px-5 py-4">
      <p className="readout text-ink-muted">{label}</p>
      <p className="tabular mt-1.5 font-[family-name:var(--font-display)] text-3xl font-bold text-ink">{value}</p>
      {hint && <p className="tabular mt-0.5 font-mono text-[11px] text-ink-muted">{hint}</p>}
    </div>
  );
}

// --- Empty state — friendly bubble -----------------------------------------

export function EmptyState({
  icon: _icon,
  title,
  description,
  action,
}: {
  icon?: ReactNode;
  title: string;
  description: string;
  action?: ReactNode;
}) {
  return (
    <div className="flex flex-col items-center rounded-3xl border-2 border-dashed border-line-strong bg-subtle/60 px-6 py-14 text-center">
      <span aria-hidden className="relative mb-4 flex size-12 items-center justify-center rounded-full bg-accent-soft">
        <span className="size-4 rounded-full bg-accent" />
        <span className="absolute -bottom-1 left-2 size-2.5 rotate-45 rounded-[3px] bg-accent-soft" />
      </span>
      <h3 className="text-lg font-bold text-ink">{title}</h3>
      <p className="mt-1 max-w-md text-sm leading-relaxed text-ink-secondary">{description}</p>
      {action && <div className="mt-5">{action}</div>}
    </div>
  );
}

// --- Skeleton ----------------------------------------------------------

export function Skeleton({ className = "" }: { className?: string }) {
  return <div className={`animate-pulse rounded-2xl bg-hovered ${className}`} aria-hidden />;
}

export function PageSkeleton() {
  return (
    <div className="space-y-4" role="status" aria-label="Loading">
      <Skeleton className="h-9 w-56" />
      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        {[0, 1, 2, 3].map((i) => <Skeleton key={i} className="h-28" />)}
      </div>
      <Skeleton className="h-64" />
    </div>
  );
}

// --- Error state ---------------------------------------------------------

export function ErrorRetry({ message, onRetry }: { message: string; onRetry: () => void }) {
  return (
    <div className="rounded-3xl border border-danger/25 bg-danger-soft px-6 py-8 text-center" role="alert">
      <p className="text-sm font-semibold text-danger">{message}</p>
      <Button variant="secondary" className="mt-4" onClick={onRetry}>Try again</Button>
    </div>
  );
}

// --- Form fields ---------------------------------------------------------

export function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return (
    <label className="block">
      <span className="mb-1.5 block text-sm font-semibold text-ink">{label}</span>
      {children}
      {hint && <span className="mt-1 block text-xs leading-relaxed text-ink-muted">{hint}</span>}
    </label>
  );
}

const inputClass =
  "w-full rounded-2xl border-2 border-line bg-card px-4 py-2 text-sm text-ink placeholder:text-ink-muted transition-colors duration-150 hover:border-line-strong focus:border-accent focus:outline-none min-h-[44px]";

export function TextInput({ className = "", ...props }: InputHTMLAttributes<HTMLInputElement>) {
  return <input className={`${inputClass} ${className}`} {...props} />;
}

export function Select(props: SelectHTMLAttributes<HTMLSelectElement>) {
  return <select className={inputClass} {...props} />;
}

export function TextArea({ className = "", ...props }: TextareaHTMLAttributes<HTMLTextAreaElement>) {
  return <textarea className={`${inputClass} min-h-[88px] ${className}`} {...props} />;
}

// --- Page header — big friendly display ------------------------------------

export function PageHeader({ title, subtitle, action }: { title: string; subtitle?: string; action?: ReactNode }) {
  return (
    <div className="mb-8 flex flex-wrap items-end justify-between gap-4">
      <div>
        <h1 className="text-[2.1rem] leading-tight text-ink">{title}</h1>
        {subtitle && <p className="mt-1 max-w-2xl text-sm text-ink-secondary">{subtitle}</p>}
      </div>
      {action}
    </div>
  );
}
