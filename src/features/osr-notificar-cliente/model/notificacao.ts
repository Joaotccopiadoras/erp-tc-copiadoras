import { emailValido, normalizarEmail } from "@/shared/lib/email";
import {
  MIN_MOTIVO_REENVIO,
  STATUS_ENVIO_CLASSE,
  STATUS_ENVIO_LABEL,
  type OsrNotificacao,
  type OsrPreparoNotificacao,
} from "@/entities/osr";

/** Prefixo das chaves de cache da notificação de uma OSR (último envio, prévia e histórico). */
export const chaveNotificacoes = (ordemId: string) => ["osr", "notificacoes", ordemId] as const;

/** Mesmos limites de fn_osr_notificacao_criar. */
export const MAX_ASSUNTO_NOTIFICACAO = 200;
export const MAX_TEXTO_NOTIFICACAO = 10_000;

export interface FormNotificacao {
  email: string;
  incluirComprovante: boolean;
  motivo: string;
  atualizarCrm: boolean;
  assunto: string;
  texto: string;
}

/** Corpo renderizado pelo servidor, com ou sem a linha do comprovante. */
export function textoPadrao(preparo: OsrPreparoNotificacao, incluirComprovante: boolean): string {
  return incluirComprovante ? preparo.texto_com_comprovante : preparo.texto;
}

/** Estado inicial: e-mail sugerido do CRM, comprovante incluído quando já existe e o texto do modelo. */
export function formInicial(preparo: OsrPreparoNotificacao): FormNotificacao {
  const incluirComprovante = preparo.comprovante.disponivel;
  return {
    email: preparo.email_sugerido ?? "",
    incluirComprovante,
    motivo: "",
    atualizarCrm: false,
    assunto: preparo.assunto,
    texto: textoPadrao(preparo, incluirComprovante),
  };
}

/** Assunto ou corpo diferentes do texto do modelo (o que vai como edição ao servidor). */
export function edicaoDoTexto(
  preparo: OsrPreparoNotificacao,
  form: FormNotificacao,
): { assunto: string | null; texto: string | null; editado: boolean } {
  const assunto = form.assunto !== preparo.assunto ? form.assunto : null;
  const texto = form.texto !== textoPadrao(preparo, form.incluirComprovante) ? form.texto : null;
  return { assunto, texto, editado: assunto !== null || texto !== null };
}

/**
 * Liga/desliga o comprovante: o corpo acompanha a troca só enquanto não foi
 * editado; editado, a linha do comprovante fica por conta de quem envia.
 */
export function alternarComprovante(preparo: OsrPreparoNotificacao, form: FormNotificacao, incluir: boolean): FormNotificacao {
  const corpoIntacto = form.texto === textoPadrao(preparo, form.incluirComprovante);
  return { ...form, incluirComprovante: incluir, texto: corpoIntacto ? textoPadrao(preparo, incluir) : form.texto };
}

/** O e-mail digitado difere do cadastro do cliente (oferece salvar no CRM). */
export function emailDiferenteDoCrm(preparo: OsrPreparoNotificacao, email: string): boolean {
  const informado = normalizarEmail(email);
  return emailValido(informado) && informado !== normalizarEmail(preparo.cliente?.email_crm);
}

/** Primeira pendência do formulário (mesmas regras do banco), ou null se pode enviar. */
export function validarNotificacao(preparo: OsrPreparoNotificacao, form: FormNotificacao): string | null {
  if (!preparo.pode_enviar) return preparo.bloqueio ?? "Não é possível notificar o cliente agora.";
  if (!emailValido(form.email)) return "Informe um e-mail válido (ex.: cliente@empresa.com.br).";
  if (form.incluirComprovante && !preparo.comprovante.disponivel) {
    return "Gere o Comprovante de entrega antes de incluí-lo no e-mail.";
  }
  if (!form.assunto.trim()) return "Informe o assunto do e-mail.";
  if (form.assunto.length > MAX_ASSUNTO_NOTIFICACAO) {
    return `O assunto pode ter no máximo ${MAX_ASSUNTO_NOTIFICACAO} caracteres.`;
  }
  if (!form.texto.trim()) return "O texto do e-mail não pode ficar vazio.";
  if (form.texto.length > MAX_TEXTO_NOTIFICACAO) {
    return `O texto pode ter no máximo ${MAX_TEXTO_NOTIFICACAO.toLocaleString("pt-BR")} caracteres.`;
  }
  if (preparo.exige_motivo && form.motivo.trim().length < MIN_MOTIVO_REENVIO) {
    return `O cliente já foi notificado. Informe o motivo do reenvio (mínimo de ${MIN_MOTIVO_REENVIO} caracteres).`;
  }
  return null;
}

/** Mesmo prazo do banco: um envio PENDENTE há mais de 10 min deixa de travar a OSR. */
const PRAZO_PENDENTE_MS = 10 * 60 * 1000;

/** Rótulo e cor do selo de um envio; PENDENTE antigo aparece como "Sem resposta". */
export function seloEnvio(n: Pick<OsrNotificacao, "status_envio" | "criado_em">): { rotulo: string; classe: string } {
  if (n.status_envio === "PENDENTE" && Date.now() - new Date(n.criado_em).getTime() > PRAZO_PENDENTE_MS) {
    return { rotulo: "Sem resposta", classe: STATUS_ENVIO_CLASSE.FALHA };
  }
  return { rotulo: STATUS_ENVIO_LABEL[n.status_envio], classe: STATUS_ENVIO_CLASSE[n.status_envio] };
}
