// Emails the Hearth inbox when someone posts on the neighbors board or lists a home.
// Called by database triggers (see supabase/schema.sql). It only accepts an id, looks the
// row up itself, ignores anything older than 10 minutes and emails each row at most once,
// so calling it directly can't be used to send arbitrary or repeated mail.
import { createClient } from "npm:@supabase/supabase-js@2";

const TO = "hearthnycmove@gmail.com";
const SITE = "https://hearth-nyc.netlify.app";

const esc = (s: unknown) =>
  String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
const hood = (h: string) => String(h || "").replace(/-/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
const money = (n: number) => "$" + Number(n || 0).toLocaleString("en-US");
const res = (msg: string, status = 200) => new Response(msg, { status });

Deno.serve(async (req) => {
  if (req.method !== "POST") return res("POST only", 405);
  let b: { table?: string; id?: string };
  try { b = await req.json(); } catch { return res("bad json", 400); }
  const table = b?.table, id = String(b?.id ?? "");
  if (!(table === "posts" || table === "listings") || !/^[0-9a-f-]{36}$/i.test(id)) return res("bad request", 400);

  const key = Deno.env.get("RESEND_API_KEY");
  if (!key) return res("RESEND_API_KEY is not set", 503);

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });

  const { data: row } = await db.from(table).select("*").eq("id", id).maybeSingle();
  if (!row) return res("not found", 404);
  if (Date.now() - Date.parse(row.created_at) > 10 * 60 * 1000) return res("too old", 200);

  const uid = table === "posts" ? row.user_id : row.owner_id;
  const { data: who } = await db.from("profiles").select("display_name,is_moderator").eq("id", uid).maybeSingle();
  if (who?.is_moderator) return res("own post", 200);
  const name = who?.display_name || "Someone";

  // At most one email per row.
  const { error: dup } = await db.from("notify_log").insert({ kind: table, id });
  if (dup) return res("already sent", 200);

  let subject: string, html: string;
  if (table === "posts") {
    const reply = !!row.parent_id;
    let parent = "";
    if (reply) {
      const { data: p } = await db.from("posts").select("body").eq("id", row.parent_id).maybeSingle();
      parent = p?.body ?? "";
    }
    subject = reply
      ? `New reply on Hearth from ${name} (${hood(row.hood)})`
      : `New ${String(row.kind || "post").toLowerCase()} on Hearth from ${name} (${hood(row.hood)})`;
    html = `<p><b>${esc(name)}</b>${row.lives_here ? " (lives here)" : ""} ${reply ? "replied" : "posted a " + esc(String(row.kind || "post").toLowerCase())} in <b>${esc(hood(row.hood))}</b>:</p>
<blockquote style="border-left:3px solid #f2694b;margin:0;padding:4px 12px;white-space:pre-wrap">${esc(row.body)}</blockquote>
${reply ? `<p style="color:#777">In reply to: “${esc(parent.slice(0, 200))}”</p>` : ""}
<p><a href="${SITE}/#neighbors">Open the neighbors board</a></p>`;
  } else {
    subject = `New listing on Hearth: ${row.title} – ${money(row.rent)}/mo in ${hood(row.hood)}`;
    html = `<p><b>${esc(name)}</b> (${esc(row.poster_role || "owner")}) just listed a home:</p>
<p><b>${esc(row.title)}</b><br>${esc(row.building)} · ${esc(row.address)} · ${esc(hood(row.hood))}<br>
${money(row.rent)}/month · ${row.beds === 0 ? "Studio" : esc(row.beds) + " bed"} · ${esc(row.baths)} bath</p>
<p>It's waiting for verification. <a href="${SITE}/#trust">Review it on Hearth</a></p>`;
  }
  html += `<p style="color:#999;font-size:12px">You get this because you're Hearth's moderator.</p>`;

  const r = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from: "Hearth <onboarding@resend.dev>", to: [TO], subject, html }),
  });
  if (!r.ok) {
    await db.from("notify_log").delete().eq("kind", table).eq("id", id); // allow a retry
    return res("email failed: " + (await r.text()).slice(0, 300), 502);
  }
  return res("sent");
});
