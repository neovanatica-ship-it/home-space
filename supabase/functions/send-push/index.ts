// Supabase Edge Function: send-push
// Mengirim push notification (Firebase Cloud Messaging HTTP v1) ke HP anggota keluarga.
// Dipanggil otomatis oleh trigger database (push_dispatch) saat ada:
//   chat baru, pemberitahuan orang tua, permintaan check-in, permintaan waktu layar, tiba/pergi.
//
// Secrets yang wajib diisi (Edge Functions → Secrets):
//   FCM_SERVICE_ACCOUNT : isi file JSON service account Firebase (utuh)
//   PUSH_SECRET         : teks rahasia bebas, sama dengan kolom secret di tabel push_config
// SUPABASE_URL & SUPABASE_SERVICE_ROLE_KEY sudah tersedia otomatis.
// Saat membuat function, MATIKAN opsi "Verify JWT".

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SB_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const VERSION = "0.18";
let SA: Record<string, string> = {};
let SA_ERR = "";
try { SA = JSON.parse(Deno.env.get("FCM_SERVICE_ACCOUNT") || "{}"); } catch (e) { SA_ERR = "FCM_SERVICE_ACCOUNT bukan JSON yang valid"; }
const SECRET = (Deno.env.get("PUSH_SECRET") || "").trim();
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, x-push-secret, authorization, apikey", "Access-Control-Allow-Methods": "GET, POST, OPTIONS" };

async function log(row: Record<string, unknown>) {
  try { await rest("push_log", { method: "POST", headers: { Prefer: "return=minimal" }, body: JSON.stringify(row) }); } catch (_) { /* abaikan */ }
}

async function rest(path: string, init: RequestInit = {}) {
  const r = await fetch(`${SB_URL}/rest/v1/${path}`, {
    ...init,
    headers: { apikey: SB_KEY, Authorization: `Bearer ${SB_KEY}`, "Content-Type": "application/json", ...(init.headers || {}) },
  });
  if (init.method === "DELETE" || (init.headers as Record<string, string> | undefined)?.Prefer === "return=minimal") return null;
  return r.json();
}

function b64url(bytes: Uint8Array) {
  let s = "";
  bytes.forEach((b) => (s += String.fromCharCode(b)));
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

let cached: { token: string; exp: number } | null = null;
async function googleToken() {
  if (cached && cached.exp > Date.now() + 60_000) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const enc = (o: unknown) => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const unsigned = enc({ alg: "RS256", typ: "JWT" }) + "." + enc({
    iss: SA.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  });
  const pem = String(SA.private_key || "").replace(/-----[^-]+-----/g, "").replace(/\s/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned)));
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: `${unsigned}.${b64url(sig)}` }),
  });
  const j = await r.json();
  if (!j.access_token) throw new Error("Gagal token Google: " + JSON.stringify(j));
  cached = { token: j.access_token, exp: Date.now() + (j.expires_in || 3600) * 1000 };
  return cached.token;
}

type Member = { id: string; display_name: string; nickname: string | null; family_role: string | null; role: string };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  // Cek kesehatan (dipakai layar "Cek notifikasi" di app) — tidak membocorkan rahasia
  if (req.method === "GET") {
    return Response.json({ ok: true, version: VERSION, fcm: !!(SA.client_email && SA.private_key), project: SA.project_id || null, secret: !!SECRET, error: SA_ERR || null }, { headers: CORS });
  }
  if (!SECRET || (req.headers.get("x-push-secret") || "").trim() !== SECRET) return new Response("forbidden", { status: 403 });
  const { table, record: r } = await req.json();
  if (!r || !r.household_id) return Response.json({ sent: 0 });

  const members: Member[] = await rest(`members?select=id,display_name,nickname,family_role,role&household_id=eq.${r.household_id}`);
  const nick = (id: string) => {
    const m = members.find((x) => x.id === id);
    return m ? (String(m.nickname || "").trim() || String(m.family_role || "").trim() || String(m.display_name || "").trim().split(/\s+/)[0]) : "Keluarga";
  };
  const parents = members.filter((m) => m.role === "parent").map((m) => m.id);

  let to: string[] = [], title = "Home-space", body = "", view = "beranda", kind = "";
  if (table === "chat_messages") {
    to = members.filter((m) => m.id !== r.member_id).map((m) => m.id);
    const sos = String(r.body || "").startsWith("🆘");
    title = sos ? "🆘 DARURAT dari " + nick(r.member_id) : r.is_alert ? "🔔 Pengumuman · " + nick(r.member_id) : "💬 " + nick(r.member_id);
    body = r.body || "";
    view = "chat";
    if (sos) kind = "sos";
  } else if (table === "notifications") {
    to = r.target_ids && r.target_ids.length
      ? r.target_ids                                                      // tujuan eksplisit (termasuk tes ke diri sendiri)
      : members.map((m) => m.id).filter((id: string) => id !== r.sender_id);
    title = r.title || "Home-space";
    body = r.body || "";
    view = r.view || "beranda";
  } else if (table === "checkin_requests") {
    to = [r.target_member_id];
    title = "📸 Permintaan check-in";
    body = nick(r.requested_by) + " minta foto check-in" + (r.reason ? ": " + r.reason : "");
    view = "checkin";
  } else if (table === "time_requests") {
    to = parents;
    title = "⏳ Permintaan waktu layar";
    body = nick(r.member_id) + " minta tambahan " + r.minutes + " menit" + (r.reason ? ": " + r.reason : "");
    view = "kontrol";
  } else if (table === "join_requests") {
    to = parents;
    title = "👋 Permintaan bergabung";
    body = `${r.display_name || r.email || "Seseorang"} ingin bergabung ke keluarga. Ketuk untuk menyetujui.`;
    view = "anggota";
  } else if (table === "place_events") {
    const pl = await rest(`family_places?select=name&id=eq.${r.place_id}`);
    to = parents;
    title = r.kind === "arrive" ? "📍 Tiba" : "🚶 Pergi";
    body = nick(r.member_id) + (r.kind === "arrive" ? " tiba di " : " pergi dari ") + ((pl && pl[0] && pl[0].name) || "tempat keluarga");
    view = "kontrol";
  }
  if (!to.length) return Response.json({ sent: 0 });

  const toks: { token: string }[] = await rest(`push_tokens?select=token&member_id=in.(${to.join(",")})`);
  if (!toks || !toks.length) {
    await log({ household_id: r.household_id, source: table, recipients: to.length, tokens: 0, sent: 0, error: "Belum ada HP tujuan yang terdaftar (push_tokens kosong)" });
    return Response.json({ sent: 0 });
  }
  let at = "";
  try { at = await googleToken(); }
  catch (e) {
    await log({ household_id: r.household_id, source: table, recipients: to.length, tokens: toks.length, sent: 0, error: String((e as Error).message || e).slice(0, 400) });
    return Response.json({ sent: 0, error: "token" }, { status: 500 });
  }
  let sent = 0, firstErr = "";
  for (const t of toks) {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${SA.project_id}/messages:send`, {
      method: "POST",
      headers: { Authorization: `Bearer ${at}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        message: kind === "sos"
          // SOS: pesan data saja → HsMessagingService di HP menyalakan alarm yang terus berbunyi sampai dimatikan
          ? { token: t.token, data: { view, kind, title, body: String(body).slice(0, 400) }, android: { priority: "HIGH", ttl: "600s" } }
          : {
            token: t.token,
            notification: { title, body: String(body).slice(0, 240) },
            data: { view, test: r.is_test ? "1" : "" },
            android: { priority: "HIGH", notification: table === "chat_messages"
              ? { channel_id: "hs_chat2", sound: "hs_chat", default_vibrate_timings: true, notification_priority: "PRIORITY_HIGH" }
              : { channel_id: "hs_push3", sound: "default", default_vibrate_timings: true, notification_priority: "PRIORITY_HIGH" } },
          },
      }),
    });
    if (res.ok) sent++;
    else {
      const e = await res.text();
      if (!firstErr) firstErr = `FCM ${res.status}: ${e.slice(0, 300)}`;
      if (/UNREGISTERED|NOT_FOUND|registration-token-not-registered/i.test(e)) {
        await rest(`push_tokens?token=eq.${encodeURIComponent(t.token)}`, { method: "DELETE" });
      }
    }
  }
  await log({ household_id: r.household_id, source: table, recipients: to.length, tokens: toks.length, sent, error: firstErr || null });
  return Response.json({ sent });
});
