"use client";

import {
  ReactNode,
  ButtonHTMLAttributes,
  ComponentPropsWithRef,
  InputHTMLAttributes,
  SelectHTMLAttributes,
  TextareaHTMLAttributes,
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
} from "react";
import { createPortal } from "react-dom";

import { describeError } from "@/lib/http";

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

/**
 * The one error surface. Takes either the thrown error (preferred — it carries
 * the failure kind) or the message a page already put in state; `describeError`
 * turns both into a heading plus a sentence, so an unreachable API reads
 * "Unable to connect to Sandesh", not a port number and a shell command.
 *
 * `onRetry` may return a promise — the button stays busy until it settles, so
 * a second failure can't be mistaken for a click that didn't register.
 */
export function ErrorRetry({
  message,
  error,
  title,
  onRetry,
}: {
  message?: string;
  error?: unknown;
  title?: string;
  onRetry?: () => unknown;
}) {
  const [retrying, setRetrying] = useState(false);
  const alive = useRef(true);
  useEffect(() => {
    alive.current = true;
    return () => {
      alive.current = false;
    };
  }, []);

  const described = describeError(error ?? message);
  const retry = async () => {
    if (!onRetry || retrying) return;
    setRetrying(true);
    try {
      await onRetry();
    } finally {
      if (alive.current) setRetrying(false);
    }
  };

  // Sits a little below the top of the content area — a card flush against the
  // header reads as a banner rather than as the state of the page.
  return (
    <div
      role="alert"
      aria-live="polite"
      className="mx-auto mt-10 flex max-w-md flex-col items-center rounded-3xl border border-danger/25 bg-danger-soft px-6 py-10 text-center sm:mt-16"
    >
      <h3 className="text-lg font-bold text-ink">{title ?? described.title}</h3>
      <p className="mt-1.5 text-sm leading-relaxed text-ink-secondary">{described.description}</p>
      {onRetry && (
        <Button variant="secondary" className="mt-5" onClick={retry} loading={retrying}>
          Try again
        </Button>
      )}
    </div>
  );
}

// --- Form fields ---------------------------------------------------------

export function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: ReactNode }) {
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

// ComponentPropsWithRef, not InputHTMLAttributes: callers that move focus onto a
// field themselves (a step that appears after the dialog already opened, so the
// dialog's own open-time focus has been and gone) need the ref through.
export function TextInput({ className = "", ...props }: ComponentPropsWithRef<"input">) {
  return <input className={`${inputClass} ${className}`} {...props} />;
}

export function Select({ className = "", ...props }: SelectHTMLAttributes<HTMLSelectElement>) {
  return <select className={`${inputClass} ${className}`} {...props} />;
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

// --- Checkbox — candy tick -------------------------------------------------

export function Checkbox({ className = "", ...props }: InputHTMLAttributes<HTMLInputElement>) {
  return (
    <input
      type="checkbox"
      className={`size-[18px] shrink-0 cursor-pointer rounded-md accent-[var(--pink)] ${className}`}
      {...props}
    />
  );
}

// --- Segmented tabs — filter pills -----------------------------------------

export function SegmentedTabs<T extends string>({
  options,
  value,
  onChange,
  ariaLabel,
}: {
  options: { value: T; label: string; count?: number }[];
  value: T;
  onChange: (v: T) => void;
  ariaLabel: string;
}) {
  return (
    <div role="group" aria-label={ariaLabel} className="inline-flex flex-wrap gap-1 rounded-full border border-line bg-subtle p-1">
      {options.map((o) => {
        const active = o.value === value;
        return (
          <button
            key={o.value}
            aria-pressed={active}
            onClick={() => onChange(o.value)}
            className={`springy inline-flex min-h-[36px] items-center gap-1.5 rounded-full px-3.5 text-sm font-semibold ${
              active ? "bg-card text-accent-strong shadow-candy" : "text-ink-secondary hover:text-ink"
            }`}
          >
            {o.label}
            {o.count !== undefined && (
              <span className={`tabular readout rounded-full px-1.5 py-0.5 ${active ? "bg-accent-soft text-accent-strong" : "bg-hovered text-ink-muted"}`}>
                {o.count}
              </span>
            )}
          </button>
        );
      })}
    </div>
  );
}

// --- IconButton — accessible icon-only -------------------------------------

export function IconButton({
  label,
  className = "",
  children,
  ...rest
}: ButtonHTMLAttributes<HTMLButtonElement> & { label: string }) {
  return (
    <button
      // Icon buttons are actions, never a form's default submit — without this an
      // IconButton inside a form steals Enter from the field the user is typing in.
      type="button"
      aria-label={label}
      title={label}
      className={`springy inline-flex size-9 items-center justify-center rounded-full text-ink-muted hover:bg-hovered hover:text-ink disabled:opacity-40 disabled:cursor-not-allowed ${className}`}
      {...rest}
    >
      {children}
    </button>
  );
}

// --- Modal — focus-trapped bubble overlay ----------------------------------

const MODAL_SIZES = { sm: "max-w-sm", md: "max-w-lg", lg: "max-w-2xl", xl: "max-w-4xl" } as const;

export function Modal({
  open,
  onClose,
  title,
  description,
  children,
  size = "md",
}: {
  open: boolean;
  onClose: () => void;
  title: string;
  description?: string;
  children: ReactNode;
  size?: keyof typeof MODAL_SIZES;
}) {
  const panelRef = useRef<HTMLDivElement>(null);
  const [mounted, setMounted] = useState(false);
  useEffect(() => setMounted(true), []);

  // Keep the latest onClose without making it an effect dependency — callers pass
  // it inline, so a fresh reference arrives on every parent render. Depending on it
  // would re-run the effect (and re-steal focus to the first focusable) on every
  // keystroke inside the dialog.
  const onCloseRef = useRef(onClose);
  useEffect(() => { onCloseRef.current = onClose; }, [onClose]);

  const queryFocusables = () =>
    Array.from(panelRef.current?.querySelectorAll<HTMLElement>(
      'a[href], button:not([disabled]), textarea, input:not([disabled]), select:not([disabled]), [tabindex]:not([tabindex="-1"])',
    ) ?? []);

  useEffect(() => {
    if (!open) return;
    const prevActive = document.activeElement as HTMLElement | null;
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    // Focus the first focusable exactly once, when the dialog opens.
    (queryFocusables()[0] ?? panelRef.current)?.focus();

    function onKey(e: KeyboardEvent) {
      if (e.key === "Escape") {
        e.preventDefault();
        onCloseRef.current();
        return;
      }
      if (e.key === "Tab") {
        // Recompute live so the trap stays correct as fields enable/disable.
        const list = queryFocusables();
        if (list.length === 0) return;
        const first = list[0];
        const last = list[list.length - 1];
        if (e.shiftKey && document.activeElement === first) {
          e.preventDefault();
          last.focus();
        } else if (!e.shiftKey && document.activeElement === last) {
          e.preventDefault();
          first.focus();
        }
      }
    }
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.body.style.overflow = prevOverflow;
      prevActive?.focus?.();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open]);

  if (!open || !mounted) return null;

  return createPortal(
    <div className="fixed inset-0 z-50 flex items-end justify-center p-3 sm:items-center sm:p-6">
      <div className="animate-fade-in absolute inset-0 bg-ink/30 backdrop-blur-sm" onClick={onClose} aria-hidden />
      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-label={title}
        tabIndex={-1}
        className={`animate-pop-in shadow-candy-lg relative max-h-[90vh] w-full ${MODAL_SIZES[size]} overflow-y-auto rounded-3xl border border-line bg-card p-6 focus:outline-none`}
      >
        <div className="mb-4 flex items-start justify-between gap-4">
          <div>
            <h2 className="font-[family-name:var(--font-display)] text-xl font-bold text-ink">{title}</h2>
            {description && <p className="mt-1 text-sm text-ink-secondary">{description}</p>}
          </div>
          <IconButton label="Close" onClick={onClose} className="-mr-1 -mt-1">
            <svg viewBox="0 0 20 20" className="size-4" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
              <path d="M5 5l10 10M15 5L5 15" />
            </svg>
          </IconButton>
        </div>
        {children}
      </div>
    </div>,
    document.body,
  );
}

// --- Drawer — right-side detail sheet --------------------------------------

export function Drawer({
  open,
  onClose,
  title,
  subtitle,
  children,
  footer,
}: {
  open: boolean;
  onClose: () => void;
  title: ReactNode;
  subtitle?: ReactNode;
  children: ReactNode;
  footer?: ReactNode;
}) {
  const panelRef = useRef<HTMLDivElement>(null);
  const [mounted, setMounted] = useState(false);
  useEffect(() => setMounted(true), []);

  // Latest onClose without it being an effect dep — see Modal for the full rationale
  // (inline handler → new ref each render → effect would re-steal focus per keystroke).
  const onCloseRef = useRef(onClose);
  useEffect(() => { onCloseRef.current = onClose; }, [onClose]);

  useEffect(() => {
    if (!open) return;
    const prevActive = document.activeElement as HTMLElement | null;
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    const focusables = () =>
      Array.from(
        panelRef.current?.querySelectorAll<HTMLElement>(
          'a[href], button:not([disabled]), textarea, input:not([disabled]), select:not([disabled]), [tabindex]:not([tabindex="-1"])',
        ) ?? [],
      );
    (focusables()[0] ?? panelRef.current)?.focus();
    function onKey(e: KeyboardEvent) {
      if (e.key === "Escape") { e.preventDefault(); onCloseRef.current(); return; }
      if (e.key === "Tab") {
        const list = focusables();
        if (list.length === 0) return;
        const first = list[0];
        const last = list[list.length - 1];
        if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
        else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
      }
    }
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.body.style.overflow = prevOverflow;
      prevActive?.focus?.();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open]);

  if (!open || !mounted) return null;

  return createPortal(
    <div className="fixed inset-0 z-50 flex justify-end">
      <div className="animate-fade-in absolute inset-0 bg-ink/30 backdrop-blur-sm" onClick={onClose} aria-hidden />
      <div
        ref={panelRef}
        role="dialog"
        aria-modal="true"
        aria-label={typeof title === "string" ? title : "Details"}
        tabIndex={-1}
        style={{ animation: "drawer-in 240ms cubic-bezier(0.34,1.1,0.64,1) both" }}
        className="shadow-candy-lg relative flex h-full w-full max-w-md flex-col border-l border-line bg-card focus:outline-none"
      >
        <div className="flex items-start justify-between gap-4 border-b border-line px-6 py-5">
          <div className="min-w-0">
            <div className="font-[family-name:var(--font-display)] text-xl font-bold text-ink">{title}</div>
            {subtitle && <div className="mt-0.5 text-sm text-ink-secondary">{subtitle}</div>}
          </div>
          <IconButton label="Close" onClick={onClose} className="-mr-1">
            <svg viewBox="0 0 20 20" className="size-4" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
              <path d="M5 5l10 10M15 5L5 15" />
            </svg>
          </IconButton>
        </div>
        <div className="min-h-0 flex-1 overflow-y-auto px-6 py-5">{children}</div>
        {footer && <div className="border-t border-line px-6 py-4">{footer}</div>}
      </div>
    </div>,
    document.body,
  );
}

// --- ConfirmDialog — guards destructive actions ----------------------------

export function ConfirmDialog({
  open,
  onClose,
  onConfirm,
  title,
  message,
  confirmLabel = "Confirm",
  variant = "danger",
  loading = false,
}: {
  open: boolean;
  onClose: () => void;
  onConfirm: () => void;
  title: string;
  message: ReactNode;
  confirmLabel?: string;
  variant?: "danger" | "primary";
  loading?: boolean;
}) {
  return (
    <Modal open={open} onClose={onClose} title={title} size="sm">
      <div className="text-sm leading-relaxed text-ink-secondary">{message}</div>
      <div className="mt-6 flex justify-end gap-2">
        <Button variant="ghost" onClick={onClose} disabled={loading}>Cancel</Button>
        <Button variant={variant} onClick={onConfirm} loading={loading}>{confirmLabel}</Button>
      </div>
    </Modal>
  );
}

// --- Toast — feedback after every mutation ---------------------------------

type ToastVariant = "success" | "error" | "info";
type Toast = { id: number; variant: ToastVariant; message: string };
const ToastCtx = createContext<{ show: (variant: ToastVariant, message: string) => void } | null>(null);

export function useToast() {
  const ctx = useContext(ToastCtx);
  if (!ctx) throw new Error("useToast must be used within <ToastProvider>");
  return ctx;
}

const toastStyles: Record<ToastVariant, string> = {
  success: "border-success/30 bg-success-soft text-success",
  error: "border-danger/30 bg-danger-soft text-danger",
  info: "border-info/30 bg-info-soft text-info",
};

export function ToastProvider({ children }: { children: ReactNode }) {
  const [toasts, setToasts] = useState<Toast[]>([]);
  const nextId = useRef(1);

  const show = useCallback((variant: ToastVariant, message: string) => {
    const id = nextId.current++;
    setToasts((t) => [...t, { id, variant, message }]);
    setTimeout(() => setToasts((t) => t.filter((x) => x.id !== id)), 4200);
  }, []);

  return (
    <ToastCtx.Provider value={{ show }}>
      {children}
      {/* Anchored top-centre so toasts never collide with bottom-anchored bulk/action bars. */}
      <div className="pointer-events-none fixed inset-x-0 top-4 z-[70] flex flex-col items-center gap-2 px-4">
        {toasts.map((t) => (
          <div
            key={t.id}
            role={t.variant === "error" ? "alert" : "status"}
            className={`animate-pop-in shadow-candy-lg pointer-events-auto flex max-w-md items-center gap-2.5 rounded-full border px-4 py-2.5 text-sm font-semibold ${toastStyles[t.variant]}`}
          >
            <span aria-hidden className="inline-block size-2 rounded-full bg-current" />
            {t.message}
          </div>
        ))}
      </div>
    </ToastCtx.Provider>
  );
}
