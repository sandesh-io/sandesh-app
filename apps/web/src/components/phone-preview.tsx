"use client";

export interface TemplateButton {
  type: "quick_reply" | "url" | "phone";
  text: string;
  url?: string;
  phone?: string;
}

// A WhatsApp phone mockup — renders a message (or full template with header /
// footer / buttons) as the customer sees it. Table-stakes for a credible
// broadcast + template builder; every premium competitor ships one.

export function PhonePreview({
  businessName = "Your business",
  body,
  category,
  headerType = "none",
  headerText,
  footerText,
  buttons = [],
}: {
  businessName?: string;
  body: string;
  category?: string | null;
  headerType?: "none" | "text" | "image" | "video" | "document";
  headerText?: string | null;
  footerText?: string | null;
  buttons?: TemplateButton[];
}) {
  const now = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  const btnIcon: Record<TemplateButton["type"], string> = { quick_reply: "↩", url: "🔗", phone: "📞" };

  return (
    <div className="mx-auto w-full max-w-[280px]">
      <div className="overflow-hidden rounded-[2rem] border-[6px] border-ink/85 bg-ink/85 shadow-candy-lg">
        <div className="flex items-center gap-2.5 bg-[#075e54] px-3 py-2.5 text-white">
          <span aria-hidden className="flex size-8 items-center justify-center rounded-full bg-white/25 text-sm font-semibold">
            {businessName.charAt(0).toUpperCase()}
          </span>
          <div className="min-w-0">
            <p className="truncate text-sm font-semibold leading-tight">{businessName}</p>
            <p className="text-[10px] leading-tight text-white/70">business account</p>
          </div>
        </div>

        <div className="min-h-[220px] bg-[#ece5dd] px-3 py-4">
          {body.trim() || headerType !== "none" ? (
            <div className="ml-auto max-w-[88%]">
              <div className="rounded-lg rounded-tl-none bg-white px-1.5 pb-1.5 pt-1.5 text-[13px] leading-relaxed text-[#111b21] shadow-sm">
                {/* Header */}
                {headerType === "text" && headerText && (
                  <p className="px-1 pb-1 font-semibold">{headerText}</p>
                )}
                {headerType !== "none" && headerType !== "text" && (
                  <div className="mb-1.5 flex h-24 items-center justify-center rounded-md bg-[#d9d3ca] text-3xl text-[#8c8579]">
                    {headerType === "image" ? "🖼" : headerType === "video" ? "🎬" : "📄"}
                  </div>
                )}
                {/* Body */}
                <p className="whitespace-pre-wrap break-words px-1">{body || "Your message…"}</p>
                {/* Footer */}
                {footerText && <p className="px-1 pt-1 text-[11px] text-[#667781]">{footerText}</p>}
                <span className="mt-0.5 block px-1 text-right text-[9px] text-[#667781]">{now} ✓✓</span>
              </div>
              {/* Buttons — WhatsApp renders these as tappable rows below the bubble */}
              {buttons.length > 0 && (
                <div className="mt-1 space-y-1">
                  {buttons.slice(0, 10).map((b, i) => (
                    <div key={i} className="flex items-center justify-center gap-1.5 rounded-lg bg-white py-2 text-[13px] font-medium text-[#0a7cff] shadow-sm">
                      <span aria-hidden className="text-[11px]">{btnIcon[b.type]}</span>
                      {b.text || "Button"}
                    </div>
                  ))}
                </div>
              )}
            </div>
          ) : (
            <p className="mt-16 text-center text-xs text-[#667781]">Your message will appear here.</p>
          )}
        </div>
      </div>
      {category && (
        <p className="mt-3 text-center text-xs text-ink-muted">
          Sent as a <span className="font-semibold text-ink">{category.toLowerCase()}</span> template
        </p>
      )}
    </div>
  );
}

/** cents → "$1.23" */
export function formatUsd(cents: number): string {
  return `$${(cents / 100).toFixed(2)}`;
}
