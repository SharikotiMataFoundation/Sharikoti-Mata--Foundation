// Supabase Edge Function: admin-create-employee
// Deploy with SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY configured as function secrets.
// Never expose the service-role key to the browser.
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
  const { data: authData, error: authError } = await admin.auth.getUser(token);
  if (authError || !authData.user) return json({ error: "Invalid login" }, 401);
  const directorId = authData.user.id;

  const { data: director, error: profileError } = await admin
    .from("smf_user_profiles")
    .select("user_id,foundation_owner_id,role,is_active")
    .eq("user_id", directorId)
    .maybeSingle();
  if (profileError || !director || director.role !== "director" || !director.is_active ||
      director.foundation_owner_id !== directorId) {
    return json({ error: "केवल सक्रिय Director कर्मचारी खाता बना सकता है।" }, 403);
  }

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  const mobile = String(body.mobile || "").replace(/\D/g, "");
  const password = String(body.password || "");
  const employeeCode = String(body.employee_code || "").trim();
  const fullName = String(body.full_name || "").trim();
  if (!/^[6-9]\d{9}$/.test(mobile)) return json({ error: "वैध 10 अंकों का मोबाइल नंबर दें।" }, 400);
  if (password.length < 8) return json({ error: "पासवर्ड कम-से-कम 8 अक्षर का होना चाहिए।" }, 400);
  if (!employeeCode || !fullName) return json({ error: "कर्मचारी का नाम और कर्मचारी ID आवश्यक हैं।" }, 400);

  const email = `emp-${mobile}@login.sharikotimatafoundation.org.in`;
  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email, password, email_confirm: true,
    user_metadata: { full_name: fullName, employee_code: employeeCode, login_type: "employee" },
  });
  if (createError || !created.user) return json({ error: createError?.message || "खाता नहीं बन पाया।" }, 400);

  const { error: insertError } = await admin.from("smf_user_profiles").insert({
    user_id: created.user.id,
    foundation_owner_id: directorId,
    role: "employee",
    employee_code: employeeCode,
    full_name: fullName,
    mobile,
    is_active: true,
  });
  if (insertError) {
    await admin.auth.admin.deleteUser(created.user.id);
    return json({ error: insertError.message }, 400);
  }
  return json({ success: true, employee_id: employeeCode, message: "कर्मचारी खाता बन गया।" });
});
