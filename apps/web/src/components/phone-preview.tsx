"use client";

// A WhatsApp phone mockup — renders the campaign message as the customer sees it.
// Table-stakes for a credible broadcast builder (every premium competitor ships one).

export function PhonePreview({
  businessName = "Your business",
  body,
  category,
}: {
  businessName?: string;
  body: string;
  category?: string | null;
}) {
  const now = new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  return (
    <div className="mx-auto w-full max-w-[280px]">
      <div className="overflow-hidden rounded-[2rem] border-[6px] border-ink/85 bg-ink/85 shadow-candy-lg">
        {/* WhatsApp chat header — kept authentically green, it's a preview of their app */}
        <div className="flex items-center gap-2.5 bg-[#075e54] px-3 py-2.5 text-white">
          <span aria-hidden className="flex size-8 items-center justify-center rounded-full bg-white/25 text-sm font-semibold">
            {businessName.charAt(0).toUpperCase()}
          </span>
          <div className="min-w-0">
            <p className="truncate text-sm font-semibold leading-tight">{businessName}</p>
            <p className="text-[10px] leading-tight text-white/70">business account</p>
          </div>
        </div>
        {/* Chat surface — WhatsApp's warm doodle beige */}
        <div className="min-h-[220px] bg-[#ece5dd] px-3 py-4">
          {body.trim() ? (
            <div className="relative ml-auto max-w-[85%] rounded-lg rounded-tl-none bg-white px-2.5 py-2 text-[13px] leading-relaxed text-[#111b21] shadow-sm">
              <p className="whitespace-pre-wrap break-words">{body}</p>
              <span className="mt-1 block text-right text-[9px] text-[#667781]">{now} ✓✓</span>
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
