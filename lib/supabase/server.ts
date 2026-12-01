import { createServerClient, type CookieOptions } from "@supabase/ssr";
import { cookies, headers } from "next/headers";
import {
  buildSharedCookieOptions,
  getLedgerDbSchema,
  getNexusAppIdentifier,
  getSupabasePublishableKey,
  getSupabaseUrl,
} from "./config";

type CookieToSet = { name: string; value: string; options?: CookieOptions };

/**
 * 标准的 Supabase SSR 服务端客户端（默认指向独立 `ledger` Schema + 同主域 Cookie）：
 * - 业务查询自动读写 `ledger.*`
 * - 需要读取 NexusHub 的 `public.integrated_apps` / `public.profiles` 时显式调用 `.schema("public")`
 */
export function createSSRClient(options: {
  getAll: () => { name: string; value: string }[];
  setAll: (cookiesToSet: CookieToSet[]) => void;
  hostname?: string;
}) {
  return createServerClient(getSupabaseUrl(), getSupabasePublishableKey(), {
    db: { schema: getLedgerDbSchema() },
    cookies: {
      getAll() {
        return options.getAll();
      },
      setAll(cookiesToSet) {
        options.setAll(
          cookiesToSet.map((c) => ({
            ...c,
            options: buildSharedCookieOptions(c.options, options.hostname),
          })),
        );
      },
    },
  });
}

type CookieStore = Awaited<ReturnType<typeof cookies>>;

/** Route Handler / Server Component 用的 SSR 客户端（cookie 写入 next/headers） */
export async function createAuthClient() {
  const [cookieStore, headerStore] = await Promise.all([cookies(), headers()]);
  const hostname = headerStore.get("host") ?? undefined;
  return createAuthClientSync(cookieStore, hostname);
}

/** 用已取得的 cookieStore 同步构造 SSR 客户端 */
export function createAuthClientSync(cookieStore: CookieStore, hostname?: string) {
  return createSSRClient({
    hostname,
    getAll: () => cookieStore.getAll(),
    setAll: (cookiesToSet) => {
      try {
        cookiesToSet.forEach(({ name, value, options }) =>
          cookieStore.set(name, value, options),
        );
      } catch {
        // Server Component 中不可写 cookie，proxy 会负责同步
      }
    },
  });
}

/** 带超时的用户校验：网络不通时不让请求卡住 */
export async function getUserWithTimeout(
  supabase: ReturnType<typeof createSSRClient>,
  accessToken?: string,
  ms = 8000,
) {
  const getUser = accessToken
    ? supabase.auth.getUser(accessToken)
    : supabase.auth.getUser();
  const timeout = new Promise<null>((resolve) => setTimeout(() => resolve(null), ms));
  return Promise.race([getUser, timeout]);
}

/**
 * 校验当前登录用户是否在 NexusHub 中被授权访问 ai-ledger。
 * 依赖 NexusHub `public.integrated_apps` 的严格 RLS (`apps_select_authorized`)：
 * - 管理员或被授权成员可查到对应应用行 -> 返回 true
 * - 未授权成员或应用已停用查不到行 -> 返回 false
 * 若尚未配置 NEXUS_APP_ID / NEXUS_APP_SLUG，默认放行以便本地独立调试。
 */
export async function checkNexusAppAccess(
  supabase: ReturnType<typeof createSSRClient>,
): Promise<boolean> {
  const ident = getNexusAppIdentifier();
  if (!ident.id && !ident.slug) return true;

  try {
    let query = supabase
      .schema("public")
      .from("integrated_apps")
      .select("id")
      .eq("is_enabled", true);

    if (ident.id) {
      query = query.eq("id", ident.id);
    } else if (ident.slug) {
      query = query.eq("slug", ident.slug);
    }

    const { data, error } = await query.maybeSingle();
    if (error) {
      console.error("[ai-ledger] NexusHub app permission check failed:", error);
      return false;
    }
    return Boolean(data);
  } catch (err) {
    console.error("[ai-ledger] NexusHub app permission check exception:", err);
    return false;
  }
}
