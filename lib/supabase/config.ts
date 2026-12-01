import type { CookieOptions } from "@supabase/ssr";

export function getSupabaseUrl(): string {
  return process.env.NEXT_PUBLIC_SUPABASE_URL?.trim() ?? "";
}

export function getSupabasePublishableKey(): string {
  return (
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY?.trim() ||
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY?.trim() ||
    ""
  );
}

/**
 * Isolated PostgreSQL schema inside the shared NexusHub Supabase project.
 * Defaults to "ledger". Expose this schema in Supabase Dashboard ->
 * Project Settings -> Data API -> Exposed schemas.
 */
export function getLedgerDbSchema(): string {
  return process.env.NEXT_PUBLIC_SUPABASE_SCHEMA?.trim() || "ledger";
}

export function getNexusHubUrl(): string {
  return process.env.NEXT_PUBLIC_NEXUS_HUB_URL?.trim().replace(/\/+$/, "") ?? "";
}

export function getNexusAppIdentifier(): { id?: string; slug?: string } {
  const id = process.env.NEXUS_APP_ID?.trim();
  if (id) return { id };
  const slug = process.env.NEXUS_APP_SLUG?.trim();
  if (slug) return { slug };
  return {};
}

export function getSharedCookieDomain(hostname?: string): string | undefined {
  const configured = process.env.NEXT_PUBLIC_COOKIE_DOMAIN?.trim();
  if (!configured) return undefined;

  if (hostname) {
    const cleanHost = hostname.split(":")[0].toLowerCase();
    if (
      cleanHost === "localhost" ||
      cleanHost === "127.0.0.1" ||
      cleanHost.endsWith(".localhost")
    ) {
      return undefined;
    }
    const bareRoot = configured.replace(/^\./, "").toLowerCase();
    if (cleanHost !== bareRoot && !cleanHost.endsWith(`.${bareRoot}`)) {
      return undefined;
    }
  }

  return configured;
}

export function buildSharedCookieOptions(
  base: CookieOptions | undefined,
  hostname?: string,
): CookieOptions {
  const domain = getSharedCookieDomain(hostname);
  const isProd = process.env.NODE_ENV === "production";

  return {
    ...base,
    path: "/",
    sameSite: base?.sameSite ?? "lax",
    secure: isProd ? true : base?.secure,
    ...(domain ? { domain } : {}),
  };
}

/**
 * Builds the login URL: prefers NexusHub unified login when NEXT_PUBLIC_NEXUS_HUB_URL
 * is configured; falls back to local /auth/login for standalone development.
 */
export function buildUnifiedLoginUrl(returnUrlOrPath: string): string {
  const hubUrl = getNexusHubUrl();
  if (hubUrl) {
    return `${hubUrl}/login?next=${encodeURIComponent(returnUrlOrPath)}`;
  }
  const safePath = returnUrlOrPath.startsWith("/") ? returnUrlOrPath : "/";
  return `/auth/login?redirectTo=${encodeURIComponent(safePath)}`;
}
