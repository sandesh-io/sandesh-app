import type { Metadata } from "next";
import { Bricolage_Grotesque, Onest, Spline_Sans_Mono } from "next/font/google";
import "./globals.css";
import { Shell } from "@/components/shell";
import { ToastProvider } from "@/components/ui";

const display = Bricolage_Grotesque({
  subsets: ["latin"],
  variable: "--font-display",
});

const body = Onest({
  subsets: ["latin"],
  variable: "--font-body",
});

const mono = Spline_Sans_Mono({
  weight: ["400", "500"],
  subsets: ["latin"],
  variable: "--font-mono-face",
});

export const metadata: Metadata = {
  title: "Sandesh — WhatsApp marketing, the official way",
  description:
    "WhatsApp Business Platform (Cloud API) marketing — campaigns, templates, opt-in contacts, shared inbox.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en" className={`${display.variable} ${body.variable} ${mono.variable} h-full antialiased`}>
      {/* suppressHydrationWarning: browser extensions inject attributes (bis_register etc.)
          into <body> before React hydrates — harmless, but noisy without this. */}
      <body className="min-h-full" suppressHydrationWarning>
        <ToastProvider>
          <Shell>{children}</Shell>
        </ToastProvider>
      </body>
    </html>
  );
}
