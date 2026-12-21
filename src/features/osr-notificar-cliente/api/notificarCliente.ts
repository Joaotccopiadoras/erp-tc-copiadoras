import { invocarFuncao } from "@/shared/lib/supabase/funcoes";

export interface NotificarClienteInput {
  ordemId: string;
  email: string;
  incluirComprovante: boolean;
  /** Obrigatório depois de um envio ENVIADO (mínimo de 5 caracteres). */
  reenvioMotivo: string | null;
  /** Grava o e-mail informado no cadastro do cliente (CRM). */
  atualizarCrm: boolean;
  /** Prévia editada no modal (null = texto do modelo, renderizado no servidor). */
  assunto: string | null;
  texto: string | null;
}

export interface NotificacaoEnviada {
  notificacao_id: string;
  status: "ENVIADO";
  destinatario: string;
  mensagem_id: string | null;
}

/**
 * Envia o e-mail ao cliente pela Edge Function osr-n8n: o banco valida e
 * registra o envio; o n8n envia; o resultado (ENVIADO/FALHA) fica no histórico.
 * Em falha, lança ErroFuncao (codigo ENVIO_FALHOU, WEBHOOK_NAO_CONFIGURADO...).
 */
export function notificarCliente(input: NotificarClienteInput): Promise<NotificacaoEnviada> {
  return invocarFuncao<NotificacaoEnviada>("osr-n8n", {
    acao: "notificar_cliente",
    ordem_id: input.ordemId,
    email: input.email,
    incluir_comprovante: input.incluirComprovante,
    reenvio_motivo: input.reenvioMotivo,
    atualizar_crm: input.atualizarCrm,
    assunto: input.assunto,
    texto: input.texto,
  });
}
