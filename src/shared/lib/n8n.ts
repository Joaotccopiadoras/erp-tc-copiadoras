import { db } from "@/shared/lib/supabase/db";

/**
 * URL do webhook n8n de um evento: variável de ambiente (prioridade) ou o
 * gatilho ativo cadastrado em Configurações > Gatilhos (sistema_webhooks).
 * Retorna null quando nenhum dos dois está configurado.
 */
export async function resolverWebhookN8n(evento: string, urlAmbiente?: string | null): Promise<string | null> {
  const doAmbiente = urlAmbiente?.trim();
  if (doAmbiente) return doAmbiente;
  const { data, error } = await db
    .from("sistema_webhooks")
    .select("url")
    .eq("evento", evento)
    .eq("ativo", true)
    .limit(1)
    .maybeSingle();
  if (error) return null;
  const url = (data as { url?: string | null } | null)?.url?.trim();
  return url || null;
}

/** POST JSON para um webhook n8n e devolve a resposta JSON (primeiro item, se vier lista). */
export async function postarWebhookN8n<T>(url: string, corpo: unknown): Promise<T> {
  let resposta: Response;
  try {
    resposta = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(corpo),
    });
  } catch {
    throw new Error("Não foi possível conectar ao n8n. Verifique a URL do webhook e se o servidor está no ar.");
  }
  if (!resposta.ok) throw new Error(`O n8n recusou o pedido (HTTP ${resposta.status}).`);
  const texto = (await resposta.text()).trim();
  if (!texto) throw new Error("O n8n não devolveu resposta. Configure o nó \"Respond to Webhook\".");
  let json: unknown;
  try {
    json = JSON.parse(texto);
  } catch {
    throw new Error("O n8n devolveu uma resposta que não é JSON. Configure o \"Respond to Webhook\" com JSON.");
  }
  return (Array.isArray(json) ? json[0] : json) as T;
}

/**
 * Abre uma aba já no clique (evita o bloqueio de pop-up) com aviso de carregamento.
 * Use `.location.href` quando o link estiver pronto ou `.close()` em caso de erro.
 */
export function abrirAbaAguardando(titulo: string): Window | null {
  const aba = window.open("", "_blank");
  if (aba) {
    aba.document.title = titulo;
    aba.document.body.style.cssText =
      "font-family:system-ui,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;background:#f8fafc;color:#334155";
    aba.document.body.textContent = `${titulo}… aguarde.`;
  }
  return aba;
}
