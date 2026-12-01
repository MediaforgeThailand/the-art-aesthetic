#!/usr/bin/env bash
# restore-from-cloud.sh — restore ข้อมูลรอบสุดท้ายจาก cloud ลง Supabase self-host (รันบน server ในฐานะ deployer)
#   ใช้: ./restore-from-cloud.sh /path/theartaesthetic-data-YYYYMMDD-HHMM.sql
# ทำอะไร: 1) backup ของเดิมใน self-host  2) truncate public + auth.users/identities + storage.objects
#          3) restore ไฟล์ data-only โดยปิด trigger  4) นับแถวเทียบ
# ข้อควรรู้: Vault secrets ไม่ถูกแตะ; app_settings ถูกทับด้วยค่า cloud → vapid_public_key ต้องคู่กับ vapid_private_key ใน Vault ของ self-host
set -euo pipefail
DUMP="${1:?ต้องระบุไฟล์ data-only .sql}"
cd ~/supabase
PSQL="docker compose exec -T db psql -U postgres -d postgres -v ON_ERROR_STOP=1"

echo "== 1) backup ของเดิมบน self-host"
mkdir -p ~/backups
docker compose exec -T db pg_dump -U postgres -d postgres -Fc --schema=public --schema=auth --schema=storage \
  > ~/backups/selfhost-before-restore-$(date +%Y%m%d-%H%M).dump
echo "   backup -> ~/backups/"

echo "== 2) truncate ตารางที่จะถูกแทนที่"
$PSQL <<'SQL'
set session_replication_role = replica;
do $$
declare t text;
begin
  select string_agg(format('%I.%I', schemaname, tablename), ', ')
    into t from pg_tables where schemaname = 'public';
  execute 'truncate ' || t || ', auth.identities, auth.users, storage.objects restart identity cascade';
end $$;
SQL

echo "== 3) restore $DUMP (ปิด trigger ระหว่าง restore)"
{ echo "set session_replication_role = replica;"; cat "$DUMP"; echo "set session_replication_role = default;"; } \
  | $PSQL -q

echo "== 4) นับแถวหลัง restore (เทียบกับตัวเลข cloud ตอน export)"
$PSQL -tA <<'SQL'
select 'auth.users', count(*) from auth.users
union all select 'auth.identities', count(*) from auth.identities
union all select 'profiles', count(*) from public.profiles
union all select 'tasks', count(*) from public.tasks
union all select 'task_files', count(*) from public.task_files
union all select 'storage.objects', count(*) from storage.objects
union all select 'sales_records', count(*) from public.sales_records;
SQL

echo "== 5) เช็ค vapid คู่กัน + cron"
$PSQL -tA <<'SQL'
select 'app_settings.vapid_public_key', left(value, 12) from public.app_settings where key = 'vapid_public_key';
select 'vault', string_agg(name, ', ') from vault.secrets;
select 'cron', string_agg(jobname || '(' || active || ')', ', ') from cron.job;
SQL
echo "เสร็จ — ต่อไปคัดลอกไฟล์ bucket ด้วย copy-storage-files.mjs แล้ว restart แอป (deployctl)"
