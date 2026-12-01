-- 对话统计栏显示偏好：随账号走，多设备同步；默认关闭。
-- 字段继承 profiles 表原有 RLS，无需新增策略。
alter table public.profiles
  add column if not exists show_stats_quick_list boolean not null default false;
