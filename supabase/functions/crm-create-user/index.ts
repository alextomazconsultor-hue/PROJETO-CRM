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
  const token = authorization.replace(/^Bearer\s+/i, "").trim();
  if (!token) return reply(401, { error: "Sessão administrativa necessária." });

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

    const { data: actor, error: actorError } = await admin
      .from("usuarios")
      .select("perfil")
      .eq("id", authData.user.id)
      .maybeSingle();
    if (actorError || actor?.perfil !== "admin") return reply(403, { error: "Somente o administrador pode criar usuários." });

    const body = await req.json();
    const nome = typeof body?.nome === "string" ? body.nome.trim() : "";
    const email = typeof body?.email === "string" ? body.email.trim().toLowerCase() : "";
    const senha = typeof body?.senha === "string" ? body.senha : "";
    const perfil = body?.perfil;
    if (nome.length < 2 || nome.length > 120) return reply(400, { error: "Informe um nome válido." });
    if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return reply(400, { error: "Informe um e-mail válido." });
    if (senha.length < 6 || senha.length > 128) return reply(400, { error: "A senha deve ter entre 6 e 128 caracteres." });
    if (!["corretor", "gestor"].includes(perfil)) return reply(400, { error: "Perfil inválido." });

    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email,
      password: senha,
      email_confirm: true,
      user_metadata: { nome },
    });
    if (createError || !created.user) return reply(400, { error: createError?.message || "Não foi possível criar o usuário." });

    const userId = created.user.id;
    const { error: profileError } = await admin.from("usuarios").insert({
      id: userId,
      nome,
      email,
      perfil,
      corretor_ref: nome,
    });
    if (profileError) {
      await admin.auth.admin.deleteUser(userId);
      return reply(500, { error: "Não foi possível salvar o perfil do usuário." });
    }

    const { data: broker, error: brokerReadError } = await admin
      .from("corretores")
      .select("id")
      .eq("nome", nome)
      .maybeSingle();
    if (brokerReadError) {
      await admin.from("usuarios").delete().eq("id", userId);
      await admin.auth.admin.deleteUser(userId);
      return reply(500, { error: "Não foi possível atualizar a equipe." });
    }
    if (!broker) {
      const { error: brokerError } = await admin.from("corretores").insert({ nome });
      if (brokerError) {
        await admin.from("usuarios").delete().eq("id", userId);
        await admin.auth.admin.deleteUser(userId);
        return reply(500, { error: "Não foi possível atualizar a equipe." });
      }
    }

    // Caso o antigo gatilho ainda esteja ativo, encerra a solicitação criada por ele.
    await admin.from("crm_access_requests")
      .update({ status: "approved", reviewed_at: new Date().toISOString(), reviewed_by: authData.user.id })
      .eq("user_id", userId);

    return reply(200, { success: true, user: { id: userId, nome, email, perfil } });
  } catch (error) {
    console.error("crm-create-user:", error);
    return reply(500, { error: "Erro interno ao criar o usuário." });
  }
});
