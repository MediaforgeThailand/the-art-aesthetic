# Export ฐานข้อมูล Supabase cloud (TheArtAesthetic) เป็นไฟล์ SQL สำหรับส่ง IT / restore บน self-host
#
# วิธีใช้ (PowerShell):
#   $env:PGPASSWORD = '<รหัส DB จาก Supabase Dashboard → Project Settings → Database>'
#   .\export-cloud-db.ps1        # pg_dump 17.6 แตกไว้แล้วที่ C:\Users\690710\pgsql-extract\pgsql\bin
#   Remove-Item Env:PGPASSWORD
#
# ต้องมี pg_dump เวอร์ชัน 17 (server เป็น Postgres 17.6) — ใช้ zip binaries ของ EDB แตกไว้ที่ไหนก็ได้ ไม่ต้องสิทธิ์ admin

param(
  [string]$PgBin = "C:\Users\690710\pgsql-extract\pgsql\bin",
  [string]$OutDir = "$PSScriptRoot",
  [ValidateSet("pooler", "direct")] [string]$Route = "pooler"
)

$ErrorActionPreference = "Stop"
$ref = "zcoqzasbtgfccuibteji"
$pgdump = Join-Path $PgBin "pg_dump.exe"
if (-not (Test-Path $pgdump)) { throw "ไม่พบ pg_dump ที่ $pgdump" }
if (-not $env:PGPASSWORD) { throw "ตั้ง `$env:PGPASSWORD ก่อนรัน (รหัส DB ของ cloud)" }

# db.<ref>.supabase.co ตอบเฉพาะ IPv6 — ในออฟฟิศส่วนใหญ่ต้องใช้ session pooler (IPv4) แทน
$psql = Join-Path $PgBin "psql.exe"
if ($Route -eq "direct") {
  $hostName = "db.$ref.supabase.co"; $user = "postgres"
} else {
  # โปรเจกต์อยู่ได้ทั้ง aws-0 หรือ aws-1 — ลองทีละตัว (ตัวจริงดูได้ที่ Dashboard → Connect → Session pooler)
  $user = "postgres.$ref"; $hostName = $null
  foreach ($cand in "aws-0-ap-southeast-2.pooler.supabase.com", "aws-1-ap-southeast-2.pooler.supabase.com") {
    & $psql -h $cand -p 5432 -U $user -d postgres -tAc "select 1" 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { $hostName = $cand; break }
  }
  if (-not $hostName) { throw "ต่อ session pooler ไม่ได้ทั้ง aws-0/aws-1 — เช็ครหัสผ่าน หรือ host จริงใน Dashboard → Connect" }
}
$common = @("-h", $hostName, "-p", "5432", "-U", $user, "-d", "postgres", "--no-owner", "--no-privileges")
$stamp = Get-Date -Format "yyyyMMdd-HHmm"
New-Item -ItemType Directory -Force $OutDir | Out-Null

Write-Host "== เชื่อมต่อ $hostName เป็น $user"

# 1) ข้อมูลอย่างเดียว (สิ่งที่ self-host ต้องใช้ — schema มาจาก supabase/migrations ใน repo อยู่แล้ว)
#    public ทั้งหมด + บัญชีผู้ใช้ (ต้องคง auth.users.id เดิม) + รายการไฟล์ใน Storage
$dataFile = Join-Path $OutDir "theartaesthetic-data-$stamp.sql"
& $pgdump @common --data-only --disable-triggers `
  --schema=public `
  --table=auth.users --table=auth.identities `
  --table=storage.buckets --table=storage.objects `
  -f $dataFile
Write-Host "   data-only  -> $dataFile ($([math]::Round((Get-Item $dataFile).Length/1MB,1)) MB)"

# 2) schema ของ public (เอาไว้เทียบกับ migrations — ไม่ใช่ตัวที่ใช้ restore)
$schemaFile = Join-Path $OutDir "theartaesthetic-schema-public-$stamp.sql"
& $pgdump @common --schema-only --schema=public -f $schemaFile
Write-Host "   schema     -> $schemaFile"

# 3) สำเนาเต็มแบบ custom format เก็บเป็น backup (restore ด้วย pg_restore เลือกส่วนได้)
$fullFile = Join-Path $OutDir "theartaesthetic-full-$stamp.dump"
& $pgdump @common -Fc `
  --schema=public --schema=auth --schema=storage --schema=cron `
  --exclude-table=auth.audit_log_entries --exclude-table=auth.refresh_tokens --exclude-table=auth.sessions `
  -f $fullFile
Write-Host "   full (Fc)  -> $fullFile ($([math]::Round((Get-Item $fullFile).Length/1MB,1)) MB)"

Write-Host ""
Write-Host "หมายเหตุ: Vault secrets ไม่อยู่ใน dump (ตั้งใจ) — ต้องตั้งใหม่บน self-host 8 ตัวตาม docs/DEPLOYMENT.md"
Write-Host "ไฟล์จริงใน bucket documents (~794 MB) ไม่อยู่ใน SQL — คัดลอกผ่าน Storage API ตาม runbook ข้อ D.4"
