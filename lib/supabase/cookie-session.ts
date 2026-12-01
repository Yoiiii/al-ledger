export type CookieSession = {
  userId: string;
  email: string | null;
  accessToken: string;
  expiresAt: number | null;
};

type CookieLike = { name: string; value: string };
type CookieStoreLike = { getAll(): CookieLike[] };

function decodeBase64Url(input: string): string {
  const padded = input
    .replace(/-/g, "+")
    .replace(/_/g, "/")
    .padEnd(Math.ceil(input.length / 4) * 4, "=");
  try {
    const binary = atob(padded);
    const bytes = Uint8Array.from(binary, (c) => c.charCodeAt(0));
    return new TextDecoder().decode(bytes);
  } catch {
    return "";
  }
}

function decodeCookieValue(raw: string): string {
  if (!raw.startsWith("base64-")) return raw;
  return decodeBase64Url(raw.slice(7));
}

function parseJwtClaims(token: string): { sub?: string; email?: string; exp?: number } {
  const parts = token.split(".");
  if (parts.length < 2) return {};
  try {
    return JSON.parse(decodeBase64Url(parts[1])) as {
      sub?: string;
      email?: string;
      exp?: number;
    };
  } catch {
    return {};
  }
}

/**
 * 只读 cookie 里的会话，不调用 getSession()/getUser()。
 * 兼容 @supabase/ssr 与 NexusHub Android WebView CookieSyncManager：
 * 若 cookie JSON 未携带 user 对象，自动从 access_token JWT 的 payload 提取 sub/email。
 */
export function readCookieSession(cookies: CookieStoreLike): CookieSession | null {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!url) return null;

  let ref: string;
  try {
    ref = new URL(url).hostname.split(".")[0];
  } catch {
    return null;
  }

  const prefix = `sb-${ref}-auth-token`;
  const all = cookies.getAll();
  let raw = all.find((c) => c.name === prefix)?.value;

  if (!raw) {
    const chunks = all
      .filter((c) => c.name.startsWith(`${prefix}.`))
      .sort((a, b) => {
        const ai = Number(a.name.slice(prefix.length + 1));
        const bi = Number(b.name.slice(prefix.length + 1));
        return ai - bi;
      });
    if (chunks.length) raw = chunks.map((c) => c.value).join("");
  }
  if (!raw) return null;

  try {
    const session = JSON.parse(decodeCookieValue(raw)) as {
      access_token?: string;
      expires_at?: number;
      user?: { id?: string; email?: string };
    };
    if (!session.access_token) return null;

    const claims = !session.user?.id ? parseJwtClaims(session.access_token) : {};
    const userId = session.user?.id || claims.sub;
    if (!userId) return null;

    const email = session.user?.email ?? claims.email ?? null;
    const expiresAt =
      typeof session.expires_at === "number"
        ? session.expires_at
        : typeof claims.exp === "number"
          ? claims.exp
          : null;

    return {
      userId,
      email,
      accessToken: session.access_token,
      expiresAt,
    };
  } catch {
    return null;
  }
}
