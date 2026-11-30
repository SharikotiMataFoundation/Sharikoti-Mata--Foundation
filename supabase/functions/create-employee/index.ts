// Supabase Edge Function: create-employee
// Deploy with SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY configured as secrets.
// Caller must be an authenticated active Director.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authHeader = req.headers.get("Authorization");
  if (!url || !serviceKey || !authHeader) return json({ error: "Server configuration or login missing" }, 401);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  const token = authHeader.replace(/^Bearer\s+/i, "");
  const { data: callerData, error: callerError } = await admin.auth.getUser(token);
  if (callerError || !callerData.user) return json({ error: "Invalid login" }, 401);

  const { data: profile } = await admin.from("smf_user_profiles")
    .select("role,is_active").eq("user_id", callerData.user.id).maybeSingle();
  if (!profile || profile.role !== "director" || profile.is_active !== true)
    return json({ error: "Only an active Director can create employee accounts" }, 403);

  let body: { fullName?: string; mobile?: string; password?: string };
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  const fullName = String(body.fullName || "").trim();
  const mobile = String(body.mobile || "").replace(/\D/g, "");
  const password = String(body.password || "");
  if (fullName.length < 2 || mobile.length < 10 || mobile.length > 15 || password.length < 8)
    return json({ error: "Name, valid mobile number and password (at least 8 characters) are required" }, 400);

  // Synthetic email is used only as the Supabase Auth username; no SMS is sent.
  const email = `${mobile}@login.sharikotimatafoundation.org.in`;
  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email, password, email_confirm: true, user_metadata: { full_name: fullName, mobile }
  });
  if (createError || !created.user) return json({ error: createError?.message || "Account creation failed" }, 400);

  const { error: profileError } = await admin.from("smf_user_profiles").insert({
    user_id: created.user.id, full_name: fullName, mobile, role: "employee", is_active: true
  });
  if (profileError) {
    await admin.auth.admin.deleteUser(created.user.id);
    return json({ error: profileError.message }, 400);
  }
  return json({ success: true, employee: { fullName, mobile, role: "employee" } }, 201);
});
