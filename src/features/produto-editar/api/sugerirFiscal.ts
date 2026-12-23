/** Webhook n8n que sugere NCM/CEST pelo nome (mesmo serviço do formulário anterior). */
const URL_FISCAL_IA = "https://n8n01-n8njoaogaia.fdumjq.easypanel.host/webhook/fiscal-ai";

export interface SugestaoFiscal {
  ncm: string;
  cest: string;
}

/** Sugestão de NCM/CEST por IA; o usuário revisa antes de salvar. */
export async function sugerirFiscalPorIA(produto: string, categoria: string | null): Promise<SugestaoFiscal> {
  const resposta = await fetch(URL_FISCAL_IA, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ produto, categoria }),
  });
  if (!resposta.ok) throw new Error(`O serviço de sugestão respondeu ${resposta.status}.`);
  const dados = (await resposta.json()) as Partial<SugestaoFiscal>;
  return { ncm: String(dados.ncm ?? "").replace(/\D/g, ""), cest: String(dados.cest ?? "").replace(/\D/g, "") };
}
