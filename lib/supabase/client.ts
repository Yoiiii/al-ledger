import { createBrowserClient } from "@supabase/ssr";
import {
  getLedgerDbSchema,
  getSharedCookieDomain,
  getSupabasePublishableKey,
  getSupabaseUrl,
} from "./config";

/**
 * 浏览器端 Supabase 客户端：
 * - 与 NexusHub 共享同主域 Cookie（NEXT_PUBLIC_COOKIE_DOMAIN）
 * - 默认业务 Schema 隔离为 `ledger`（NEXT_PUBLIC_SUPABASE_SCHEMA）
 */
export function createClient() {
  const hostname =
    typeof window !== "undefined" ? window.location.hostname : undefined;
  const domain = getSharedCookieDomain(hostname);

  return createBrowserClient(getSupabaseUrl(), getSupabasePublishableKey(), {
    db: { schema: getLedgerDbSchema() },
    cookieOptions: {
      path: "/",
      sameSite: "lax",
      secure: process.env.NODE_ENV === "production",
      ...(domain ? { domain } : {}),
    },
  });
}
