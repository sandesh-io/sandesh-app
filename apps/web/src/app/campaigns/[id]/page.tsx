import { CampaignDetail } from "./campaign-detail";

// Campaign ids live in Postgres, so a static export cannot know them at build
// time. Prerender one placeholder page (out/campaigns/_.html); Cloudflare
// rewrites /campaigns/<real id> onto it (public/_redirects) and the client
// reads the id back off the URL. See src/lib/route-segment.ts.
export function generateStaticParams() {
  return [{ id: "_" }];
}

export const dynamicParams = false;

export default function Page() {
  return <CampaignDetail />;
}
