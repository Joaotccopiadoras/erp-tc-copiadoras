// Edge Function osr-n8n — proxy autenticado entre o ERP e o n8n (Recondicionamento).
//
// O navegador nunca vê a URL do n8n nem a service_role:
//   - o JWT do usuário é repassado ao banco (RLS e permissões valem);
//   - o payload é montado no servidor (fn_osr_payload_pdf);
//   - o POST ao n8n vai assinado (X-TC-Timestamp + X-TC-Signature, HMAC-SHA256);
//   - a service_role (secret da função) só apaga arquivos do bucket: os da
//     lixeira (osr_arquivos_remover, lida com o JWT do usuário) e os órfãos
//     da pasta de uma OSR visível ao usuário.
//
// Ações (POST JSON):
//   { "acao": "gerar_pdf", "ordem_id": "uuid", "via": "OPERACIONAL" | "GERENCIAL" | "COMPROVANTE_ENTREGA" }
//   { "acao": "limpar_arquivos", "ordem_id": "uuid" (opcional) }  esvazia a lixeira da empresa
//                                                     e varre órfãos da pasta da OSR
//   { "acao": "limpar_pdfs", "offset": 0 }            (somente administrador)
//   { "acao": "notificar_cliente", "ordem_id": "uuid", "email": "cliente@x.com.br",
//     "incluir_comprovante": true, "reenvio_motivo": "..." (após ENVIADO), "atualizar_crm": false,
//     "assunto": "..." e "texto": "..." (opcionais: prévia editada no modal) }
//     registra o envio (PENDENTE) com o JWT do usuário, chama o n8n assinado e
//     grava ENVIADO ou FALHA com a service_role (o usuário não confirma o próprio envio)
//
// Secrets: N8N_SHARED_SECRET (obrigatório); N8N_URL_OSR_GERAR_PDF e
// N8N_URL_OSR_NOTIFICAR_CLIENTE_EMAIL (opcionais, usados quando não há gatilho
// ativo do evento em Configurações).
// SUPABASE_URL, SUPABASE_ANON_KEY e SUPABASE_SERVICE_ROLE_KEY já existem no runtime.

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import { CORS_HEADERS, erro, json, mensagemDe, postarAssinado } from "../_shared/n8n.ts";

const BUCKET = "osr-anexos";
const EVENTO_PDF = "osr_gerar_pdf";
const EVENTO_EMAIL = "osr_notificar_cliente_email";
/** Validade do link do comprovante enviado no e-mail (segundos): 7 dias. */
const VALIDADE_COMPROVANTE_EMAIL = 7 * 24 * 60 * 60;
const VIAS = ["OPERACIONAL", "GERENCIAL", "COMPROVANTE_ENTREGA"] as const;
type Via = (typeof VIAS)[number];
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** Validade das URLs das fotos enviadas ao n8n (segundos). */
const VALIDADE_FOTOS = 30 * 60;
/** Arquivo sem registro na OSR só é órfão depois deste tempo (upload em andamento). */
const IDADE_MINIMA_ORFAO_MS = 60 * 60 * 1000;
const LOTE_LIXEIRA = 100;

interface PayloadPdf {
  versao: number;
  destino: { bucket: string; storage_path: string };
}
interface RespostaN8n {
  storage_path?: string | null;
  file_url?: string | null;
}
interface RegistroPdf {
  via: Via;
  versao: number;
  arquivo: string;
}
interface FotoComprovante {
  storage_path: string;
  url?: string | null;
}
interface PayloadComprovante {
  itens_entregues?: { fotos?: FotoComprovante[] }[];
  itens_descarte?: { fotos?: FotoComprovante[] }[];
  fotos_gerais?: FotoComprovante[];
}
interface PayloadNotificacao {
  notificacao_id: string;
  destinatario: string;
  comprovante: { incluir: boolean; storage_path: string | null; url_assinada?: string | null };
}
interface RespostaEmail {
  status?: string | null;
  mensagem_id?: string | null;
  erro?: string | null;
}
interface ResultadoLixeira {
  removidos: number;
  falhas: number;
}

function env(nome: string): string {
  const v = Deno.env.get(nome);
  if (!v) throw new Error(`Variável ${nome} não configurada na Edge Function.`);
  return v;
}

/** URL do webhook: gatilho ativo da empresa (RLS) ou secret de fallback. */
async function urlWebhook(usuario: SupabaseClient, evento: string): Promise<string | null> {
  const { data } = await usuario
    .from("sistema_webhooks")
    .select("url")
    .eq("evento", evento)
    .eq("ativo", true)
    .order("criado_em", { ascending: false })
    .limit(1)
    .maybeSingle();
  const daEmpresa = (data as { url?: string } | null)?.url?.trim();
  return daEmpresa || Deno.env.get(`N8N_URL_${evento.toUpperCase()}`)?.trim() || null;
}

/**
 * Esvazia a lixeira da empresa do usuário: a fila é lida com o JWT (RLS por
 * empresa) e só então a service_role apaga os arquivos do bucket.
 */
async function processarLixeira(usuario: SupabaseClient, admin: SupabaseClient): Promise<ResultadoLixeira> {
  const { data, error } = await usuario
    .from("osr_arquivos_remover")
    .select("id, tenant_id, storage_path")
    .is("removido_em", null)
    .lt("tentativas", 5)
    .order("criado_em")
    .limit(LOTE_LIXEIRA);
  if (error) {
    console.error("Falha ao ler a lixeira:", error.message);
    return { removidos: 0, falhas: 0 };
  }
  const fila = ((data ?? []) as { id: string; tenant_id: string; storage_path: string }[]).filter((f) =>
    f.storage_path.startsWith(`${f.tenant_id}/`),
  );
  if (fila.length === 0) return { removidos: 0, falhas: 0 };

  // Arquivo já inexistente não é erro: o Storage devolve a lista sem ele
  const { error: erroRemover } = await admin.storage.from(BUCKET).remove(fila.map((f) => f.storage_path));
  const removidos = erroRemover ? [] : fila.map((f) => f.id);
  const falhas = erroRemover ? fila.map((f) => ({ id: f.id, erro: erroRemover.message })) : [];
  if (erroRemover) console.error("Falha ao apagar arquivos da lixeira:", erroRemover.message);

  const { data: r, error: erroRegistro } = await usuario.rpc("fn_osr_arquivos_registrar_resultado", {
    p_removidos: removidos,
    p_falhas: falhas,
  });
  if (erroRegistro) console.error("Falha ao registrar a lixeira:", erroRegistro.message);
  return (r as ResultadoLixeira | null) ?? { removidos: 0, falhas: falhas.length };
}

/**
 * Arquivos soltos na pasta {tenant}/{ordem}/ (fora de pdf/) sem registro em
 * osr_anexos: upload cujo registro falhou. Só apaga com mais de 1 hora.
 */
async function varrerOrfaos(usuario: SupabaseClient, admin: SupabaseClient, ordemId: string): Promise<number> {
  const { data: ordem, error: erroOrdem } = await usuario
    .from("osr_ordens")
    .select("id, tenant_id")
    .eq("id", ordemId)
    .maybeSingle();
  if (erroOrdem || !ordem) return 0;
  const pasta = `${ordem.tenant_id}/${ordem.id}`;

  const { data: arquivos, error: erroLista } = await admin.storage.from(BUCKET).list(pasta, { limit: 1000 });
  if (erroLista) {
    console.error("Falha ao listar", pasta, erroLista.message);
    return 0;
  }
  // Sem a lista de anexos não há como saber o que é órfão: não apaga nada
  const { data: anexos, error: erroAnexos } = await usuario.from("osr_anexos").select("storage_path").eq("ordem_id", ordemId);
  if (erroAnexos) {
    console.error("Falha ao ler anexos da OSR:", erroAnexos.message);
    return 0;
  }
  const registrados = new Set((anexos ?? []).map((a: { storage_path: string }) => a.storage_path));
  const limite = Date.now() - IDADE_MINIMA_ORFAO_MS;
  const orfaos = (arquivos ?? [])
    .filter((a) => a.id) // pastas (pdf/) vêm sem id
    .filter((a) => new Date(a.created_at ?? Date.now()).getTime() < limite)
    .map((a) => `${pasta}/${a.name}`)
    .filter((caminho) => !registrados.has(caminho));
  if (orfaos.length === 0) return 0;

  const { data, error } = await admin.storage.from(BUCKET).remove(orfaos);
  if (error) {
    console.error("Falha ao apagar órfãos:", error.message, orfaos);
    return 0;
  }
  return data?.length ?? 0;
}

/** URL assinada (JWT do usuário, política do bucket) para cada foto do comprovante. */
async function assinarFotos(usuario: SupabaseClient, payload: PayloadComprovante): Promise<void> {
  const fotos: FotoComprovante[] = [
    ...(payload.itens_entregues ?? []).flatMap((i) => i.fotos ?? []),
    ...(payload.itens_descarte ?? []).flatMap((i) => i.fotos ?? []),
    ...(payload.fotos_gerais ?? []),
  ];
  if (fotos.length === 0) return;
  const { data, error } = await usuario.storage
    .from(BUCKET)
    .createSignedUrls(fotos.map((f) => f.storage_path), VALIDADE_FOTOS);
  if (error) throw new Error(`Não foi possível preparar as fotos do comprovante: ${error.message}`);
  const porCaminho = new Map((data ?? []).map((u) => [u.path, u.signedUrl]));
  for (const f of fotos) f.url = porCaminho.get(f.storage_path) ?? null;
}

async function gerarPdf(usuario: SupabaseClient, admin: SupabaseClient, ordemId: string, via: Via): Promise<Response> {
  const url = await urlWebhook(usuario, EVENTO_PDF);
  if (!url) {
    return erro(
      'Geração de PDF não configurada: cadastre um gatilho ativo com o evento "osr_gerar_pdf" em Configurações > Gatilhos e Webhooks.',
      412,
      "WEBHOOK_NAO_CONFIGURADO",
    );
  }

  // 1. Payload montado no banco com o JWT do usuário (Via Gerencial exige permissão;
  //    Comprovante exige OSR concluída e leva só as fotos marcadas para o cliente)
  const { data: payload, error: erroPayload } = await usuario.rpc("fn_osr_payload_pdf", { p_ordem_id: ordemId, p_via: via });
  if (erroPayload) return erro(mensagemDe(erroPayload), erroPayload.code === "42501" ? 403 : 400, "PAYLOAD");
  if (via === "COMPROVANTE_ENTREGA") {
    try {
      await assinarFotos(usuario, payload as PayloadComprovante);
    } catch (e) {
      return erro(mensagemDe(e), 500, "FOTOS");
    }
  }
  const destino = (payload as PayloadPdf).destino.storage_path;
  const pasta = destino.slice(0, destino.lastIndexOf("/") + 1);

  // 2. n8n gera no Gotenberg e grava em destino.storage_path
  let resposta: RespostaN8n | null;
  try {
    resposta = await postarAssinado<RespostaN8n | null>(url, env("N8N_SHARED_SECRET"), payload);
  } catch (e) {
    return erro(mensagemDe(e), 502, "N8N");
  }
  const arquivo = (resposta?.storage_path ?? resposta?.file_url ?? "").trim();
  if (!arquivo) return erro("O n8n não devolveu storage_path nem file_url do PDF gerado.", 502, "N8N_RESPOSTA");
  if (!/^https:\/\//i.test(arquivo) && !arquivo.startsWith(pasta)) {
    return erro("O n8n devolveu um caminho fora da pasta de PDFs desta OSR.", 502, "N8N_CAMINHO");
  }

  // 3. Registra a versão (JWT do usuário); a retenção manda as antigas para a lixeira
  const { data: registro, error: erroRegistro } = await usuario.rpc("fn_osr_registrar_pdf", {
    p_ordem_id: ordemId,
    p_via: via,
    p_arquivo: arquivo,
  });
  if (erroRegistro) return erro(mensagemDe(erroRegistro), 400, "REGISTRO");
  const r = registro as RegistroPdf;

  // 4. Esvazia a lixeira (versões antigas e anexos excluídos)
  const { removidos } = await processarLixeira(usuario, admin);

  // 5. Link temporário (política do bucket aplicada ao usuário)
  let link = arquivo;
  if (!/^https:\/\//i.test(arquivo)) {
    const { data: assinada, error: erroLink } = await usuario.storage.from(BUCKET).createSignedUrl(arquivo, 600);
    if (erroLink) return erro(`PDF gerado, mas não foi possível criar o link: ${erroLink.message}`, 500, "LINK");
    link = assinada.signedUrl;
  }

  return json({ via: r.via, versao: r.versao, arquivo: r.arquivo, url: link, removidos });
}

/**
 * Notificação assistida ao cliente: o banco valida e registra o envio
 * (PENDENTE) com o JWT do usuário; o resultado do n8n é gravado com a
 * service_role, para que ninguém marque o próprio envio como ENVIADO.
 */
async function notificarCliente(
  usuario: SupabaseClient,
  admin: SupabaseClient,
  entrada: {
    ordemId: string;
    email: string;
    incluirComprovante: boolean;
    reenvioMotivo: string | null;
    atualizarCrm: boolean;
    assunto: string | null;
    texto: string | null;
  },
): Promise<Response> {
  const url = await urlWebhook(usuario, EVENTO_EMAIL);
  if (!url) {
    return erro(
      'Envio de e-mail não configurado: cadastre um gatilho ativo com o evento "osr_notificar_cliente_email" em Configurações > Gatilhos e Webhooks.',
      412,
      "WEBHOOK_NAO_CONFIGURADO",
    );
  }

  // 1. Validação e registro PENDENTE (OSR concluída, e-mail, motivo de reenvio, um pendente por OSR)
  const { data, error } = await usuario.rpc("fn_osr_notificacao_criar", {
    p_ordem_id: entrada.ordemId,
    p_email: entrada.email,
    p_incluir_comprovante: entrada.incluirComprovante,
    p_reenvio_motivo: entrada.reenvioMotivo,
    p_atualizar_crm: entrada.atualizarCrm,
    p_assunto: entrada.assunto,
    p_texto: entrada.texto,
  });
  if (error) return erro(mensagemDe(error), error.code === "42501" ? 403 : 400, "NOTIFICACAO");
  const payload = data as PayloadNotificacao;

  const concluir = async (status: "ENVIADO" | "FALHA", mensagemId: string | null, detalhe: string | null) => {
    const { error: erroConcluir } = await admin.rpc("fn_osr_notificacao_concluir", {
      p_notificacao_id: payload.notificacao_id,
      p_status: status,
      p_mensagem_id: mensagemId,
      p_erro: detalhe,
    });
    if (erroConcluir) console.error("Falha ao gravar o resultado da notificação:", erroConcluir.message);
  };

  // 2. Link do comprovante (7 dias), assinado com a política do bucket do usuário
  const caminho = payload.comprovante.storage_path;
  if (payload.comprovante.incluir && caminho) {
    if (/^https:\/\//i.test(caminho)) {
      payload.comprovante.url_assinada = caminho;
    } else {
      const { data: assinada, error: erroLink } = await usuario.storage
        .from(BUCKET)
        .createSignedUrl(caminho, VALIDADE_COMPROVANTE_EMAIL);
      if (erroLink) {
        const detalhe = `Não foi possível preparar o link do comprovante: ${erroLink.message}`;
        await concluir("FALHA", null, detalhe);
        return erro(detalhe, 500, "COMPROVANTE");
      }
      payload.comprovante.url_assinada = assinada.signedUrl;
    }
  }

  // 3. n8n envia o e-mail e responde {status, mensagem_id, erro}
  let resposta: RespostaEmail | null = null;
  let falha: string | null = null;
  try {
    resposta = await postarAssinado<RespostaEmail | null>(url, env("N8N_SHARED_SECRET"), payload, 60_000);
  } catch (e) {
    falha = mensagemDe(e);
  }
  const enviado = !falha && String(resposta?.status ?? "").toUpperCase() === "ENVIADO";
  if (!enviado) falha = falha ?? (resposta?.erro?.trim() || "O n8n não confirmou o envio do e-mail.");
  const mensagemId = resposta?.mensagem_id?.trim() || null;
  await concluir(enviado ? "ENVIADO" : "FALHA", mensagemId, falha);

  if (!enviado) return erro(`E-mail não enviado: ${falha}`, 502, "ENVIO_FALHOU");
  return json({ notificacao_id: payload.notificacao_id, status: "ENVIADO", destinatario: payload.destinatario, mensagem_id: mensagemId });
}

/** Limpeza retroativa: mantém só as versões ativas do histórico em cada pasta pdf/. */
async function limparPdfs(usuario: SupabaseClient, admin: SupabaseClient, offset: number): Promise<Response> {
  const { data, error } = await usuario.rpc("fn_osr_pdfs_aplicar_retencao", { p_offset: offset, p_limite: 50 });
  if (error) return erro(mensagemDe(error), error.code === "42501" ? 403 : 400, "RETENCAO");
  const lote = data as { total: number; offset: number; ordens: { pasta: string; manter: string[] }[] };

  let removidos = 0;
  for (const o of lote.ordens) {
    const { data: arquivos, error: erroLista } = await admin.storage.from(BUCKET).list(o.pasta, { limit: 1000 });
    if (erroLista) {
      console.error("Falha ao listar", o.pasta, erroLista.message);
      continue;
    }
    const manter = new Set(o.manter);
    const apagar = (arquivos ?? [])
      .filter((a) => a.id && a.name.toLowerCase().endsWith(".pdf"))
      .map((a) => `${o.pasta}/${a.name}`)
      .filter((caminho) => !manter.has(caminho));
    if (apagar.length === 0) continue;
    const { data: apagados, error: erroApagar } = await admin.storage.from(BUCKET).remove(apagar);
    if (erroApagar) console.error("Falha ao apagar PDFs antigos:", erroApagar.message, apagar);
    else removidos += apagados?.length ?? 0;
  }

  const proximo = lote.offset + lote.ordens.length;
  return json({ total: lote.total, processadas: lote.ordens.length, removidos, proximo_offset: proximo < lote.total ? proximo : null });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  if (req.method !== "POST") return erro("Método não permitido.", 405, "METODO");

  const authorization = req.headers.get("Authorization");
  if (!authorization) return erro("Sessão ausente. Entre no sistema novamente.", 401, "SESSAO");

  try {
    const supabaseUrl = env("SUPABASE_URL");
    const usuario = createClient(supabaseUrl, env("SUPABASE_ANON_KEY"), {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: auth, error: erroAuth } = await usuario.auth.getUser();
    if (erroAuth || !auth.user) return erro("Sessão inválida ou expirada. Entre no sistema novamente.", 401, "SESSAO");

    const admin = createClient(supabaseUrl, env("SUPABASE_SERVICE_ROLE_KEY"), {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const corpo = (await req.json().catch(() => null)) as Record<string, unknown> | null;
    const acao = corpo?.acao;

    if (acao === "gerar_pdf") {
      const ordemId = String(corpo?.ordem_id ?? "");
      const via = String(corpo?.via ?? "").toUpperCase() as Via;
      if (!UUID.test(ordemId)) return erro("OSR inválida.", 400, "PARAMETRO");
      if (!VIAS.includes(via)) return erro("Via inválida: use OPERACIONAL, GERENCIAL ou COMPROVANTE_ENTREGA.", 400, "PARAMETRO");
      return await gerarPdf(usuario, admin, ordemId, via);
    }
    if (acao === "limpar_arquivos") {
      const ordemId = corpo?.ordem_id ? String(corpo.ordem_id) : null;
      if (ordemId && !UUID.test(ordemId)) return erro("OSR inválida.", 400, "PARAMETRO");
      const lixeira = await processarLixeira(usuario, admin);
      const orfaos = ordemId ? await varrerOrfaos(usuario, admin, ordemId) : 0;
      return json({ ...lixeira, orfaos });
    }
    if (acao === "notificar_cliente") {
      const ordemId = String(corpo?.ordem_id ?? "");
      if (!UUID.test(ordemId)) return erro("OSR inválida.", 400, "PARAMETRO");
      const motivo = typeof corpo?.reenvio_motivo === "string" ? corpo.reenvio_motivo.trim() : "";
      const texto = (v: unknown) => (typeof v === "string" && v.trim() ? v : null);
      return await notificarCliente(usuario, admin, {
        ordemId,
        email: String(corpo?.email ?? "").trim(),
        incluirComprovante: corpo?.incluir_comprovante === true,
        reenvioMotivo: motivo || null,
        atualizarCrm: corpo?.atualizar_crm === true,
        assunto: texto(corpo?.assunto),
        texto: texto(corpo?.texto),
      });
    }
    if (acao === "limpar_pdfs") {
      const offset = Math.max(0, Number(corpo?.offset ?? 0) || 0);
      return await limparPdfs(usuario, admin, offset);
    }
    return erro("Ação desconhecida.", 400, "ACAO");
  } catch (e) {
    console.error(e);
    return erro(mensagemDe(e), 500, "INTERNO");
  }
});
