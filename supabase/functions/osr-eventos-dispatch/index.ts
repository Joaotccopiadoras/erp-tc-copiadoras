// Edge Function osr-eventos-dispatch — entrega a fila osr_eventos ao n8n.
//
// Chamada sem usuário (verify_jwt = false), por:
//   - Database Webhook do Supabase em INSERT na tabela osr_eventos;
//   - (opcional) pg_cron + pg_net a cada 5 minutos, para as novas tentativas.
// Proteção: cabeçalho x-tc-dispatch-secret igual ao secret OSR_EVENTOS_SECRET.
// O corpo recebido é ignorado: a função sempre lê a fila no banco.
//
// Fluxo por lote (até 20 eventos):
//   1. fn_osr_eventos_reservar (service_role, SKIP LOCKED): eventos PENDENTE,
//      FALHA vencidos ou PROCESSANDO travados há mais de 10 min, com a URL do
//      gatilho ativo da empresa do evento e o payload enxuto (sem custos);
//   2. POST assinado ao n8n (X-TC-Timestamp + X-TC-Signature, HMAC-SHA256);
//      basta o HTTP 2xx (o corpo da resposta é ignorado);
//   3. fn_osr_eventos_resultado: ENVIADO, FALHA (nova tentativa com espera
//      crescente, até 8) ou IGNORADO (empresa sem gatilho nem secret).
//
// Secrets: OSR_EVENTOS_SECRET e N8N_SHARED_SECRET (obrigatórios);
// N8N_URL_OSR_CONCLUIDA (opcional, quando a empresa não tem gatilho ativo).

import { createClient } from "npm:@supabase/supabase-js@2";
import { enviarAssinado, erro, json, mensagemDe } from "../_shared/n8n.ts";

const LOTE = 20;
const TIMEOUT_N8N_MS = 30_000;

interface EventoReservado {
  id: string;
  evento: string;
  tentativa: number;
  url: string | null;
  payload: Record<string, unknown>;
}

function env(nome: string): string {
  const v = Deno.env.get(nome);
  if (!v) throw new Error(`Variável ${nome} não configurada na Edge Function.`);
  return v;
}

/** Comparação em tempo constante (não vaza o segredo pelo tempo de resposta). */
function iguais(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diferenca = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diferenca |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diferenca === 0;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return erro("Método não permitido.", 405, "METODO");

  try {
    const segredo = req.headers.get("x-tc-dispatch-secret") ?? "";
    if (!segredo || !iguais(segredo, env("OSR_EVENTOS_SECRET"))) {
      return erro("Não autorizado.", 401, "NAO_AUTORIZADO");
    }
    const segredoN8n = env("N8N_SHARED_SECRET");

    const admin = createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"), {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data, error } = await admin.rpc("fn_osr_eventos_reservar", { p_limite: LOTE });
    if (error) return erro(mensagemDe(error), 500, "RESERVA");
    const eventos = (data ?? []) as EventoReservado[];

    const contagem = { processados: eventos.length, enviados: 0, falhas: 0, ignorados: 0 };
    for (const ev of eventos) {
      const url = ev.url?.trim() || Deno.env.get(`N8N_URL_${ev.evento.toUpperCase()}`)?.trim() || null;
      let status: "ENVIADO" | "FALHA" | "IGNORADO";
      let detalhe: string | null = null;

      if (!url) {
        status = "IGNORADO";
        detalhe = `Sem gatilho ativo para o evento "${ev.evento}".`;
      } else if (!/^https:\/\//i.test(url)) {
        status = "IGNORADO";
        detalhe = "A URL do gatilho precisa começar com https://.";
      } else {
        try {
          // Basta o HTTP 2xx: o corpo da resposta do n8n não importa aqui
          const resposta = await enviarAssinado(url, segredoN8n, { ...ev.payload, tentativa: ev.tentativa }, TIMEOUT_N8N_MS);
          await resposta.body?.cancel();
          status = "ENVIADO";
        } catch (e) {
          status = "FALHA";
          detalhe = mensagemDe(e);
        }
      }

      const { error: erroResultado } = await admin.rpc("fn_osr_eventos_resultado", {
        p_evento_id: ev.id,
        p_status: status,
        p_erro: detalhe,
      });
      if (erroResultado) console.error("Falha ao gravar o resultado do evento", ev.id, erroResultado.message);

      if (status === "ENVIADO") contagem.enviados++;
      else if (status === "FALHA") contagem.falhas++;
      else contagem.ignorados++;
    }

    return json(contagem);
  } catch (e) {
    console.error(e);
    return erro(mensagemDe(e), 500, "INTERNO");
  }
});
