# scripts/cutover — ย้ายข้อมูลรอบสุดท้ายจาก Supabase cloud ไป server บริษัท

ลำดับในวันย้าย (รายละเอียด docs/DEPLOYMENT.md + runbook):

1. `export-cloud-db.ps1` (Windows ที่มี pg_dump 17) — dump data-only จาก cloud ผ่าน session pooler
2. scp ไฟล์ .sql ไป server → `restore-from-cloud.sh <ไฟล์>` (รันเป็น deployer ใน ~/supabase) — backup ของเดิม, truncate, restore, นับแถว
3. `copy-storage-files.mjs` — คัดลอกไฟล์ bucket documents/problem-images ที่เพิ่มหลังสำเนาก่อนหน้า (ต้องใช้ service role key ทั้ง 2 ฝั่ง)
4. restart แอป (`deployctl`) แล้วรัน checklist หลังย้าย
5. merge branch นี้เข้า main → Vercel จะ redirect theartbb.com ไป http://192.168.59.41:4101 (ใช้ได้เฉพาะในออฟฟิศ) และ unschedule cron บน cloud
