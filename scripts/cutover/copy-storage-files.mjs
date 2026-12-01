// copy-storage-files.mjs — คัดลอกไฟล์ใน Supabase Storage จาก cloud → self-host (รันจากเครื่องที่ถึงทั้ง 2 ฝั่ง)
//   ตั้ง env แล้วรัน:  node copy-storage-files.mjs [--since 2026-11-06] [--bucket documents] [--dry]
//     SRC_URL=https://zcoqzasbtgfccuibteji.supabase.co   SRC_KEY=<service role key ของ cloud>
//     DST_URL=http://192.168.59.41:4199                   DST_KEY=<service role key ของ self-host>
// ข้ามไฟล์ที่ปลายทางมีแล้วและขนาดเท่ากัน จึงรันซ้ำได้ (idempotent) — ใช้ fetch ตรง ไม่ต้องติดตั้ง package
const arg = (k, d) => { const i = process.argv.indexOf(k); return i > -1 ? process.argv[i + 1] : d; };
const SINCE = arg("--since", "1970-01-01");
const BUCKETS = (arg("--bucket", "documents,problem-images")).split(",");
const DRY = process.argv.includes("--dry");
const { SRC_URL, SRC_KEY, DST_URL, DST_KEY } = process.env;
if (!SRC_URL || !SRC_KEY || !DST_URL || !DST_KEY) { console.error("ตั้ง SRC_URL SRC_KEY DST_URL DST_KEY ก่อน"); process.exit(1); }
const H = (k) => ({ apikey: k, Authorization: `Bearer ${k}` });

async function listAll(base, key, bucket, prefix = "") {
  const out = [];
  let offset = 0;
  for (;;) {
    const r = await fetch(`${base}/storage/v1/object/list/${bucket}`, {
      method: "POST", headers: { ...H(key), "Content-Type": "application/json" },
      body: JSON.stringify({ prefix, limit: 1000, offset, sortBy: { column: "name", order: "asc" } }),
    });
    if (!r.ok) throw new Error(`list ${bucket}/${prefix}: ${r.status} ${await r.text()}`);
    const items = await r.json();
    for (const it of items) {
      const p = prefix ? `${prefix}/${it.name}` : it.name;
      if (it.id === null) out.push(...await listAll(base, key, bucket, p)); // โฟลเดอร์
      else out.push({ path: p, size: it.metadata?.size ?? 0, mime: it.metadata?.mimetype ?? "application/octet-stream", updated: it.updated_at ?? it.created_at });
    }
    if (items.length < 1000) break;
    offset += 1000;
  }
  return out;
}

let copied = 0, skipped = 0, failed = 0, bytes = 0;
for (const bucket of BUCKETS) {
  console.log(`== bucket ${bucket}`);
  const src = (await listAll(SRC_URL, SRC_KEY, bucket)).filter(f => f.updated >= SINCE);
  const dst = new Map((await listAll(DST_URL, DST_KEY, bucket)).map(f => [f.path, f.size]));
  console.log(`   ต้นทาง ${src.length} ไฟล์ (ตั้งแต่ ${SINCE}), ปลายทางมี ${dst.size} ไฟล์`);
  for (const f of src) {
    if (dst.get(f.path) === f.size) { skipped++; continue; }
    if (DRY) { console.log(`   [dry] ${f.path} (${f.size} B)`); copied++; continue; }
    try {
      const g = await fetch(`${SRC_URL}/storage/v1/object/${bucket}/${f.path}`, { headers: H(SRC_KEY) });
      if (!g.ok) throw new Error(`download ${g.status}`);
      const body = await g.arrayBuffer();
      const u = await fetch(`${DST_URL}/storage/v1/object/${bucket}/${f.path}`, {
        method: "POST", headers: { ...H(DST_KEY), "Content-Type": f.mime, "x-upsert": "true" }, body,
      });
      if (!u.ok) throw new Error(`upload ${u.status} ${await u.text()}`);
      copied++; bytes += body.byteLength;
      if (copied % 50 === 0) console.log(`   ...${copied} ไฟล์ ${(bytes / 1048576).toFixed(0)} MB`);
    } catch (e) { failed++; console.error(`   FAIL ${bucket}/${f.path}: ${e.message}`); }
  }
}
console.log(`เสร็จ: คัดลอก ${copied} ข้าม ${skipped} ล้มเหลว ${failed} รวม ${(bytes / 1048576).toFixed(1)} MB`);
process.exit(failed ? 2 : 0);
