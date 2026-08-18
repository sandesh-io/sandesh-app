import { WorkspaceDetail } from "./workspace-detail";

// One prerendered placeholder for the whole route — see the note in
// src/lib/route-segment.ts and the rewrite in public/_redirects.
export function generateStaticParams() {
  return [{ id: "_" }];
}

export const dynamicParams = false;

export default function Page() {
  return <WorkspaceDetail />;
}
