import {
  checkNexusAppAccess,
  createAuthClient,
  createAuthClientSync,
  getUserWithTimeout,
} from "@/lib/supabase/server";
import { readCookieSession } from "./cookie-session";

// 进程内缓存已完成懒初始化的用户 ID，避免每次请求重复调用 RPC
const initializedUsers = new Set<string>();

async function ensureLedgerInitialized(
  supabase: ReturnType<typeof createAuthClientSync>,
  userId: string,
) {
  if (initializedUsers.has(userId)) return;
  const { error } = await supabase.rpc("ensure_user_initialized");
  if (!error) {
    initializedUsers.add(userId);
  } else {
    console.error("[ai-ledger] ensure_user_initialized failed:", error);
  }
}

/**
 * 从共享 cookie 会话取当前用户，校验 NexusHub 应用授权，并按需懒初始化账本数据。
 */
export async function requireUserId() {
  const [{ cookies, headers }] = await Promise.all([import("next/headers")]);
  const [cookieStore, headerStore] = await Promise.all([cookies(), headers()]);
  const hostname = headerStore.get("host") ?? undefined;
  const session = readCookieSession(cookieStore);

  let supabase: ReturnType<typeof createAuthClientSync>;
  let userId: string;
  let email: string | null;

  if (session && (!session.expiresAt || session.expiresAt * 1000 > Date.now())) {
    supabase = createAuthClientSync(cookieStore, hostname);
    userId = session.userId;
    email = session.email;
  } else {
    supabase = await createAuthClient();
    const { data, error } = (await getUserWithTimeout(supabase)) ?? {
      data: null,
      error: null,
    };
    const user = !error ? data?.user : null;
    if (user) {
      userId = user.id;
      email = user.email ?? null;
    } else if (session) {
      userId = session.userId;
      email = session.email;
    } else {
      throw new Error("UNAUTHENTICATED");
    }
  }

  const allowed = await checkNexusAppAccess(supabase);
  if (!allowed) {
    throw new Error("FORBIDDEN");
  }

  await ensureLedgerInitialized(supabase, userId);

  return { supabase, userId, email };
}

/** 把数据层异常映射成 HTTP 状态码与提示 */
export function errorStatus(e: unknown): { status: number; message: string } | null {
  if (!(e instanceof Error)) return null;
  if (e.message === "UNAUTHENTICATED") return { status: 401, message: "未登录" };
  if (e.message === "NOT_FOUND") return { status: 404, message: "记录不存在" };
  if (e.message === "FORBIDDEN") return { status: 403, message: "无权访问该应用或资源" };
  const code = (e as { code?: string }).code;
  if (code === "23503") return { status: 400, message: "关联数据不存在" };
  if (code === "23505") return { status: 409, message: "记录已存在" };
  if (code === "23514") return { status: 400, message: "数据不符合约束" };
  if (code === "22P02") return { status: 400, message: "ID 格式不合法" };
  return null;
}
