"use client";

import { useState } from "react";

// Single-series activity bars — "messages sent per day, last 7 days".
// dataviz: one series → title names it, no legend; direct value labels; per-bar
// hover tooltip; recessive baseline; a visually-hidden table carries the data for
// screen readers and CVD/print. Accent pink validated ≥3:1 on the surface.
export function ActivityChart({ data }: { data: { date: string; label: string; count: number }[] }) {
  const [hover, setHover] = useState<number | null>(null);
  const max = Math.max(1, ...data.map((d) => d.count));
  const total = data.reduce((a, d) => a + d.count, 0);

  return (
    <figure className="m-0">
      <figcaption className="sr-only">Messages sent per day over the last 7 days. Total {total}.</figcaption>
      <div className="flex h-40 items-end gap-2" role="img" aria-label={`Messages sent per day, last 7 days. Total ${total}.`}>
        {data.map((d, i) => {
          const h = d.count === 0 ? 0 : Math.max(6, Math.round((d.count / max) * 128));
          return (
            <div
              key={d.date}
              className="group relative flex flex-1 flex-col items-center justify-end gap-1.5"
              onMouseEnter={() => setHover(i)}
              onMouseLeave={() => setHover(null)}
            >
              {/* value label — selective is fine on a 7-point set */}
              <span className={`tabular font-mono text-[11px] ${d.count > 0 ? "text-ink-secondary" : "text-transparent"}`}>{d.count}</span>
              <div
                className="w-full rounded-t-md bg-accent transition-[height,background-color] duration-300"
                style={{ height: `${h}px`, backgroundColor: hover === i ? "var(--pink-strong)" : undefined }}
              />
              <span className="font-mono text-[10px] text-ink-muted">{d.label}</span>
              {hover === i && (
                <div className="pointer-events-none absolute -top-8 z-10 whitespace-nowrap rounded-full bg-ink px-2.5 py-1 text-[11px] font-semibold text-white shadow-candy">
                  {d.count} sent
                </div>
              )}
            </div>
          );
        })}
      </div>
      {/* baseline */}
      <div className="mt-0 h-px bg-line" aria-hidden />
      {/* a11y / print data table */}
      <table className="sr-only">
        <caption>Messages sent per day, last 7 days</caption>
        <thead><tr><th>Day</th><th>Messages sent</th></tr></thead>
        <tbody>{data.map((d) => <tr key={d.date}><td>{d.label}</td><td>{d.count}</td></tr>)}</tbody>
      </table>
    </figure>
  );
}
