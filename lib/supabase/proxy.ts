import { NextResponse, type NextRequest } from "next/server";
import { hasEnvVars } from "../utils";
import {
  buildUnifiedLoginUrl,
  getNexusAppIdentifier,
  getNexusHubUrl,
} from "./config";
import { readCookieSession } from "./cookie-session";
import { checkNexusAppAccess, createSSRClient } from "./server";

/**
 * 全站登录态守卫 + Supabase 同主域会话刷新 + NexusHub 应用级权限校验：
 * - 每次页面请求调用 auth.getUser()，续期后的 Cookie 自动按共享主域写回响应。
 * - 已接入 NexusHub（配置 NEXT_PUBLIC_NEXUS_HUB_URL）时，未登录统一跳 NexusHub 登录页并在登录后回跳。
 * - 已配置 NEXUS_APP_ID / NEXUS_APP_SLUG 时，通过 NexusHub `public.integrated_apps` RLS 校验应用授权，
 *   无权用户访问页面跳转 /forbidden，调用 /api/* 直接返回 403。
 */
export async function updateSession(request: NextRequest) {
  let response = NextResponse.next({ request });
  if (!hasEnvVars) return response;

  const hostname = request.nextUrl.hostname;
  const supabase = createSSRClient({
    hostname,
    getAll: () => request.cookies.getAll(),
    setAll: (cookiesToSet) => {
      cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
      response = NextResponse.next({ request });
      cookiesToSet.forEach(({ name, value, options }) =>
        response.cookies.set(name, value, options),
      );
    },
  });

  let user: { id: string } | null = null;
  try {
    const getUser = supabase.auth.getUser();
    const timeout = new Promise<null>((r) => setTimeout(() => r(null), 8000));
    const result = await Promise.race([getUser, timeout]);
    user = result?.data?.user ? { id: result.data.user.id } : null;
  } catch {
    /* 网络异常时回退本地 cookie 判定 */
  }
  const signedIn = Boolean(user) || Boolean(readCookieSession(request.cookies));

  const pathname = request.nextUrl.pathname;
  const isAuthPath = pathname === "/auth" || pathname.startsWith("/auth/");
  const isForbiddenPath = pathname === "/forbidden";
  const isApi = pathname.startsWith("/api");
  const wantsHtml = request.headers.get("accept")?.includes("text/html") ?? false;
  const hubConfigured = Boolean(getNexusHubUrl());
  const isPublicPage = !hubConfigured && pathname === "/";

  // 未登录：接入 NexusHub 时统一跳门户登录，否则跳站内 /auth/login
  if (!signedIn && !isAuthPath && !isForbiddenPath && !isPublicPage && (!isApi || wantsHtml)) {
    const from = pathname + request.nextUrl.search;
    const returnTarget = hubConfigured
      ? request.url
      : from.startsWith("/auth") || from.startsWith("/api")
        ? "/"
        : from;
    const targetUrl = buildUnifiedLoginUrl(returnTarget);
    const redirect = NextResponse.redirect(
      targetUrl.startsWith("http") ? targetUrl : new URL(targetUrl, request.url),
    );
    response.cookies.getAll().forEach((c) => redirect.cookies.set(c.name, c.value, c));
    return redirect;
  }

  // 已登录：校验 NexusHub 应用访问权限（防止无权成员直链访问子应用）
  const appIdent = getNexusAppIdentifier();
  if (signedIn && (appIdent.id || appIdent.slug) && !isAuthPath && !isForbiddenPath) {
    const allowed = await checkNexusAppAccess(supabase);
    if (!allowed) {
      if (isApi && !wantsHtml) {
        return NextResponse.json(
          { error: "无权访问该应用，请联系 NexusHub 管理员授权" },
          { status: 403 },
        );
      }
      const forbiddenUrl = request.nextUrl.clone();
      forbiddenUrl.pathname = "/forbidden";
      forbiddenUrl.search = "";
      return NextResponse.redirect(forbiddenUrl);
    }
  }

  return response;
}
