import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigin = "https://alextomazconsultor-hue.github.io";
const corsHeaders = {
  "Access-Control-Allow-Origin": allowedOrigin,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply(405, { error: "Método não permitido." });

  const origin = req.headers.get("origin");
  if (origin && origin !== allowedOrigin) return reply(403, { error: "Origem não autorizada." });

  const authorization = req.headers.get("authorization") || "";
  const token = authorization.replace(/^Bearer\\s+/i, "").trim();
  if (!token) return reply(401, { error: "Sessão necessária." });

  const url = Deno.env.get("SUPABASE_URL");
  const secretKeysRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
  let secretKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (secretKeysRaw) {
    try {
      const secretKeys = JSON.parse(secretKeysRaw);
      secretKey = secretKeys.default || secretKey;
    } catch (error) {
      console.error("Secret key config inválida:", error);
    }
  }
  if (!url || !secretKey) return reply(500, { error: "Configuração segura do Supabase indisponível." });

  const admin = createClient(url, secretKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    const { data: authData, error: authError } = await admin.auth.getUser(token);
    if (authError || !authData.user) return reply(401, { error: "Sessão inválida ou expirada." });

    const { data: profile, error: profileError } = await admin
      .from("usuarios")
      .select("id,email,nome,perfil,corretor_ref")
      .eq("id", authData.user.id)
      .maybeSingle();

    if (profileError) {
      console.error("crm-get-profile query:", profileError);
      return reply(500, { error: "Não foi possível consultar o perfil." });
    }
    if (!profile) return reply(404, { error: "Perfil do usuário não encontrado." });

    return reply(200, { profile });
  } catch (error) {
    console.error("crm-get-profile:", error);
    return reply(500, { error: "Erro interno ao consultar o perfil." });
  }
});
