/** Client-side preview of a template body: {{n}} substitution, blank {{1}} ⇒ contact name. */
export function renderTemplate(body: string, values: string[], contactName: string): string {
  return body.replace(/\{\{(\d+)\}\}/g, (_, n) => {
    const idx = Number(n) - 1;
    const v = values[idx] ?? "";
    return idx === 0 && v === "" ? contactName : v;
  });
}
