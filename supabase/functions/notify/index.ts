// Edge Function "notify": sends a phone alert to every saved device.
// Called by the database trigger in 05_notify.sql. Turn "Verify JWT" OFF for this function.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

Deno.serve(async (req) => {
  if (req.headers.get("x-notify-secret") !== Deno.env.get("NOTIFY_SECRET")) {
    console.error("notify: secret did not match");
    return new Response("no", { status: 401 });
  }
  const { title, body } = await req.json();
  console.log("notify called:", title, "|", body);
  try {
    webpush.setVapidDetails(Deno.env.get("VAPID_SUBJECT")!, Deno.env.get("VAPID_PUBLIC_KEY")!, Deno.env.get("VAPID_PRIVATE_KEY")!);
  } catch (e) {
    console.error("notify: VAPID setup failed:", String(e));
    return new Response("vapid error: " + String(e), { status: 500 });
  }
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, (Deno.env.get("SERVICE_KEY") ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"))!);
  const { data: subs, error } = await sb.from("push_subs").select("*");
  if (error) { console.error("notify: could not read push_subs:", error.message); return new Response("db error: " + error.message, { status: 500 }); }
  const payload = JSON.stringify({ title, body, url: "/admin.html" });
  const results: string[] = [];
  await Promise.all((subs ?? []).map(async (s) => {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload);
      results.push("sent");
    } catch (e) {
      console.error("notify: push failed", e.statusCode, e.body ?? String(e));
      results.push("failed " + e.statusCode);
      if (e.statusCode === 404 || e.statusCode === 410) await sb.from("push_subs").delete().eq("endpoint", s.endpoint);
    }
  }));
  return new Response(JSON.stringify({ devices: (subs ?? []).length, results }), { headers: { "Content-Type": "application/json" } });
});
