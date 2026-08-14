import { JoinForm } from "./join-form";

// Invite tokens are single-use secrets minted by the API (InvitationMailer), so
// a static export has nothing to prerender. One placeholder page stands in for
// the route; Cloudflare rewrites /join/<token> onto it (public/_redirects) and
// the client reads the token off the URL. The mailer's link keeps working
// unchanged, which is the whole reason for the rewrite.
export function generateStaticParams() {
  return [{ token: "_" }];
}

export const dynamicParams = false;

export default function Page() {
  return <JoinForm />;
}
