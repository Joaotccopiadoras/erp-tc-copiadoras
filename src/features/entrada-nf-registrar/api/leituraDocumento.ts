import { documentoDaIa, lerXmlNfe, type DocumentoLido } from "../model/documentoLido";

/** Leitura por IA de PDF/imagem (fluxo n8n já usado pela tela antiga). */
const WEBHOOK_VISION_DOCS = "https://n8n01-n8njoaogaia.fdumjq.easypanel.host/webhook/vision-docs";

/** Procura o objeto da nota em qualquer nível da resposta do n8n. */
function extrairPayload(obj: unknown): Record<string, unknown> | null {
  if (!obj) return null;
  if (typeof obj === "string") {
    try {
      return extrairPayload(JSON.parse(obj.replace(/```json/g, "").replace(/```/g, "").trim()));
    } catch {
      return null;
    }
  }
  if (typeof obj === "object") {
    const o = obj as Record<string, unknown>;
    if (o.numero_nf || o.numero_do_pedido || o.fornecedor || o.vendedor || o.itens) return o;
    for (const v of Object.values(o)) {
      const achado = extrairPayload(v);
      if (achado) return achado;
    }
  }
  return null;
}

/** XML de NF-e: leitura local. PDF/imagem: IA no n8n. */
export async function lerDocumento(arquivo: File): Promise<DocumentoLido> {
  const ehXml = arquivo.type.includes("xml") || /\.xml$/i.test(arquivo.name);
  if (ehXml) return lerXmlNfe(await arquivo.text());

  const corpo = new FormData();
  corpo.append("file", arquivo);
  const resposta = await fetch(WEBHOOK_VISION_DOCS, { method: "POST", body: corpo });
  if (!resposta.ok) throw new Error(`Falha na leitura por IA (HTTP ${resposta.status}).`);
  const texto = await resposta.text();
  let json: unknown;
  try {
    json = JSON.parse(texto);
  } catch {
    throw new Error("A leitura por IA não retornou um JSON válido.");
  }
  if ((json as { message?: string })?.message === "Workflow got started.") {
    throw new Error("O webhook do n8n precisa responder quando o último nó terminar (opção Respond).");
  }
  const dados = extrairPayload(json);
  if (!dados) throw new Error("A IA processou o arquivo, mas não encontrou os dados da nota.");
  return documentoDaIa(dados);
}
