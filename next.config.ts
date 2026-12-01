import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // 允许从局域网 IP 访问 dev server 的字体与 HMR WebSocket（Next.js 16 跨 origin 防护）
  allowedDevOrigins: ["10.9.2.6"],
  cacheComponents: true,
  experimental: {
    agentUpgrade: "security",
  },
};

export default nextConfig;