// Utilitários das Edge Functions que falam com o n8n (runtime Deno do Supabase).

export const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

/** Resposta JSON com CORS. Erros: { erro, codigo } em pt-BR. */
export function json(corpo: unknown, status = 200): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json; charset=utf-8" },
  });
}

export function erro(mensagem: string, status = 400, codigo = "ERRO"): Response {
  return json({ erro: mensagem, codigo }, status);
}

function hex(buffer: ArrayBuffer): string {
  return Array.from(new Uint8Array(buffer))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/**
 * Assinatura enviada ao n8n:
 *   X-TC-Timestamp: segundos Unix
 *   X-TC-Signature: "sha256=" + hex(HMAC-SHA256(segredo, `${timestamp}.${corpo}`))
 * O corpo assinado é exatamente a string enviada no POST.
 */
export async function assinarCorpo(segredo: string, timestamp: string, corpo: string): Promise<string> {
  const chave = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(segredo),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const assinatura = await crypto.subtle.sign("HMAC", chave, new TextEncoder().encode(`${timestamp}.${corpo}`));
  return `sha256=${hex(assinatura)}`;
}

/** POST assinado ao n8n; lança erro legível em falha de rede, tempo esgotado ou HTTP fora de 2xx. */
export async function enviarAssinado(url: string, segredo: string, payload: unknown, timeoutMs = 90_000): Promise<Response> {
  const corpo = JSON.stringify(payload);
  const timestamp = Math.floor(Date.now() / 1000).toString();
  const assinatura = await assinarCorpo(segredo, timestamp, corpo);

  let resposta: Response;
  try {
    resposta = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-TC-Timestamp": timestamp, "X-TC-Signature": assinatura },
      body: corpo,
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (e) {
    const tempo = e instanceof DOMException && e.name === "TimeoutError";
    throw new Error(tempo ? "O n8n não respondeu a tempo." : "Não foi possível conectar ao n8n.");
  }
  if (!resposta.ok) {
    await resposta.body?.cancel();
    throw new Error(`O n8n recusou o pedido (HTTP ${resposta.status}).`);
  }
  return resposta;
}

/** POST assinado ao n8n; devolve o JSON da resposta (primeiro item se vier lista). */
export async function postarAssinado<T>(url: string, segredo: string, payload: unknown, timeoutMs = 90_000): Promise<T> {
  const resposta = await enviarAssinado(url, segredo, payload, timeoutMs);
  const texto = (await resposta.text()).trim();
  if (!texto) throw new Error('O n8n não devolveu resposta. Configure o nó "Respond to Webhook" com JSON.');
  let dados: unknown;
  try {
    dados = JSON.parse(texto);
  } catch {
    throw new Error("O n8n devolveu uma resposta que não é JSON.");
  }
  return (Array.isArray(dados) ? dados[0] : dados) as T;
}

/** Mensagem legível de um erro do PostgREST/Supabase. */
export function mensagemDe(e: unknown): string {
  if (e && typeof e === "object" && "message" in e) return String((e as { message: unknown }).message);
  return String(e);
}
