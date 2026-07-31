import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Traced, self-contained server bundle — the Docker image ships .next/standalone
  // instead of a full node_modules. See apps/web/Dockerfile.
  output: "standalone",
};

export default nextConfig;
