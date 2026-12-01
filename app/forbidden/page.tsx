import Link from "next/link";
import { ShieldAlert, ArrowLeft } from "lucide-react";
import { getNexusHubUrl } from "@/lib/supabase/config";

export default function ForbiddenPage() {
  const hubUrl = getNexusHubUrl();

  return (
    <div className="relative flex min-h-screen items-center justify-center bg-[#0B0D17] px-4 text-slate-100 antialiased">
      <div className="pointer-events-none fixed -right-20 -top-20 z-0 h-72 w-72 rounded-full bg-rose-600/20 blur-[90px]" />
      <div className="pointer-events-none fixed -left-24 bottom-1/4 z-0 h-80 w-80 rounded-full bg-indigo-600/15 blur-[90px]" />

      <div className="glass relative z-10 w-full max-w-sm rounded-2xl border border-white/10 p-7 text-center">
        <div className="mx-auto mb-4 flex h-14 w-14 items-center justify-center rounded-2xl bg-rose-500/15 text-rose-400">
          <ShieldAlert className="h-7 w-7" />
        </div>
        <h1 className="text-lg font-bold">暂无此应用访问权限</h1>
        <p className="mt-2 text-[13px] leading-relaxed text-slate-400">
          你已登录统一账号，但当前账号未被授权访问「AI 记账」。请联系 NexusHub
          管理员在「成员与权限」中为你开通授权。
        </p>

        <div className="mt-6 flex flex-col gap-2.5">
          {hubUrl ? (
            <a
              href={hubUrl}
              className="flex h-11 items-center justify-center gap-1.5 rounded-xl bg-gradient-to-r from-indigo-500 to-violet-600 text-[13.5px] font-semibold text-white shadow-lg shadow-indigo-500/30 transition hover:opacity-90"
            >
              <ArrowLeft className="h-4 w-4" />
              返回 NexusHub 工作台
            </a>
          ) : (
            <Link
              href="/"
              className="flex h-11 items-center justify-center gap-1.5 rounded-xl bg-gradient-to-r from-indigo-500 to-violet-600 text-[13.5px] font-semibold text-white shadow-lg shadow-indigo-500/30 transition hover:opacity-90"
            >
              <ArrowLeft className="h-4 w-4" />
              返回首页
            </Link>
          )}
        </div>
      </div>
    </div>
  );
}
