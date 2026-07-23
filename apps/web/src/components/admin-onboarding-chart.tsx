"use client";

import { useEffect, useRef, useState } from "react";
import { AdminOnboardingPoint } from "@/lib/admin-api";

// Two-series onboarding lines — "workspaces and users created per day".
// dataviz: change-over-time → lines, one shared axis; 2 series → legend row +
// crosshair tooltip; 2px lines, 8px hover markers with a 2px surface ring;
// recessive grid; labels wear text tokens; sr-only table for screen readers.
// Palette validated (scripts/validate_palette.js, light, #ffffff surface):
// #d61f7a (= --pink) + #1d6fa8 — all six checks PASS, protan ΔE 8.6.
const SERIES = [
  { key: "workspaces" as const, label: "Workspaces", color: "#d61f7a" },
  { key: "users" as const, label: "Users", color: "#1d6fa8" },
];

const PAD = { top: 12, right: 12, bottom: 24, left: 34 };
const HEIGHT = 220;

function fmtTick(date: string): string {
  return new Date(`${date}T00:00:00`).toLocaleDateString(undefined, { day: "numeric", month: "short" });
}

export function AdminOnboardingChart({ data }: { data: AdminOnboardingPoint[] }) {
  const wrapRef = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(0);
  const [hover, setHover] = useState<number | null>(null);

  useEffect(() => {
    const el = wrapRef.current;
    if (!el) return;
    const ro = new ResizeObserver(([entry]) => setWidth(entry.contentRect.width));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  const n = data.length;
  const innerW = Math.max(0, width - PAD.left - PAD.right);
  const innerH = HEIGHT - PAD.top - PAD.bottom;
  const rawMax = Math.max(1, ...data.flatMap((d) => [d.workspaces, d.users]));
  // Nice ceiling so the top gridline is a round number.
  const step = Math.max(1, Math.ceil(rawMax / 4));
  const yMax = step * 4;

  const x = (i: number) => PAD.left + (n <= 1 ? innerW / 2 : (i / (n - 1)) * innerW);
  const y = (v: number) => PAD.top + innerH - (v / yMax) * innerH;
  const ticks = [0, step, step * 2, step * 3, yMax];
  const xTickEvery = Math.max(1, Math.ceil(n / 5));

  function onMove(e: React.MouseEvent<SVGSVGElement>) {
    if (!n || !innerW) return;
    const rect = e.currentTarget.getBoundingClientRect();
    const px = e.clientX - rect.left - PAD.left;
    setHover(Math.min(n - 1, Math.max(0, Math.round((px / innerW) * (n - 1)))));
  }

  const hovered = hover === null ? null : data[hover];

  return (
    <figure className="m-0">
      <figcaption className="sr-only">Workspaces and users created per day over the last {n} days.</figcaption>

      {/* Legend — identity is never color-alone: dot + text token label. */}
      <div className="mb-3 flex items-center gap-5">
        {SERIES.map((s) => (
          <span key={s.key} className="flex items-center gap-2 text-xs font-medium text-ink-secondary">
            <span aria-hidden className="size-2.5 rounded-full" style={{ backgroundColor: s.color }} />
            {s.label}
          </span>
        ))}
      </div>

      <div ref={wrapRef} className="relative w-full">
        {width > 0 && (
          <svg
            width={width}
            height={HEIGHT}
            role="img"
            aria-label={`Workspaces and users created per day, last ${n} days.`}
            onMouseMove={onMove}
            onMouseLeave={() => setHover(null)}
          >
            {/* Recessive grid + y labels */}
            {ticks.map((t) => (
              <g key={t}>
                <line x1={PAD.left} x2={width - PAD.right} y1={y(t)} y2={y(t)} stroke="var(--line)" strokeWidth="1" />
                <text x={PAD.left - 8} y={y(t) + 3.5} textAnchor="end" className="fill-ink-muted font-mono text-[10px]">
                  {t}
                </text>
              </g>
            ))}

            {/* x tick labels */}
            {data.map((d, i) =>
              i % xTickEvery === 0 || i === n - 1 ? (
                <text key={d.date} x={x(i)} y={HEIGHT - 6} textAnchor="middle" className="fill-ink-muted font-mono text-[10px]">
                  {fmtTick(d.date)}
                </text>
              ) : null,
            )}

            {/* crosshair */}
            {hover !== null && (
              <line x1={x(hover)} x2={x(hover)} y1={PAD.top} y2={PAD.top + innerH} stroke="var(--line-strong)" strokeWidth="1" />
            )}

            {/* series lines + hover markers (8px marker, 2px surface ring) */}
            {SERIES.map((s) => (
              <g key={s.key}>
                <polyline
                  points={data.map((d, i) => `${x(i)},${y(d[s.key])}`).join(" ")}
                  fill="none"
                  stroke={s.color}
                  strokeWidth="2"
                  strokeLinejoin="round"
                  strokeLinecap="round"
                />
                {hover !== null && (
                  <circle cx={x(hover)} cy={y(data[hover][s.key])} r="4" fill={s.color} stroke="var(--card)" strokeWidth="2" />
                )}
              </g>
            ))}
          </svg>
        )}

        {/* Tooltip — values in ink tokens, colored dots carry identity. */}
        {hovered && hover !== null && width > 0 && (
          <div
            className="pointer-events-none absolute z-10 -translate-x-1/2 rounded-2xl border border-line bg-card px-3 py-2 shadow-candy"
            style={{ left: Math.min(Math.max(x(hover), 70), width - 70), top: -8 }}
          >
            <p className="whitespace-nowrap font-mono text-[10px] text-ink-muted">{fmtTick(hovered.date)}</p>
            {SERIES.map((s) => (
              <p key={s.key} className="flex items-center gap-1.5 whitespace-nowrap text-xs text-ink-secondary">
                <span aria-hidden className="size-2 rounded-full" style={{ backgroundColor: s.color }} />
                {s.label} <span className="tabular font-semibold text-ink">{hovered[s.key]}</span>
              </p>
            ))}
          </div>
        )}
      </div>

      {/* a11y / print data table */}
      <table className="sr-only">
        <caption>Workspaces and users created per day, last {n} days</caption>
        <thead>
          <tr><th>Date</th><th>Workspaces</th><th>Users</th></tr>
        </thead>
        <tbody>
          {data.map((d) => (
            <tr key={d.date}><td>{d.date}</td><td>{d.workspaces}</td><td>{d.users}</td></tr>
          ))}
        </tbody>
      </table>
    </figure>
  );
}
