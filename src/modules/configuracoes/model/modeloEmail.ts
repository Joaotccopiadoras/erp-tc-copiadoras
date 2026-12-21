import type { VariavelEmail } from "./eventosWebhook";

/** Mesmos limites de sistema_email_templates (migration 20261221_sistema_email_templates). */
export const MAX_ASSUNTO_EMAIL = 200;
export const MAX_CORPO_EMAIL = 10_000;

/** Marcações {{...}} do texto que não são variáveis do evento (o banco as deixa como estão). */
export function variaveisDesconhecidas(texto: string, variaveis: readonly VariavelEmail[]): string[] {
  const validas = new Set(variaveis.map((v) => v.chave));
  const encontradas = Array.from(texto.matchAll(/\{\{([^{}]*)\}\}/g), (m) => m[1]);
  return Array.from(new Set(encontradas.filter((chave) => !validas.has(chave))));
}

/** Primeira pendência do modelo, ou null se pode salvar. */
export function validarModeloEmail(assunto: string, corpo: string): string | null {
  if (!assunto.trim()) return "Informe o assunto do e-mail.";
  if (assunto.length > MAX_ASSUNTO_EMAIL) return `O assunto pode ter no máximo ${MAX_ASSUNTO_EMAIL} caracteres.`;
  if (/[\r\n]/.test(assunto)) return "O assunto deve ficar em uma linha só.";
  if (!corpo.trim()) return "Informe o corpo do e-mail.";
  if (corpo.length > MAX_CORPO_EMAIL) return `O corpo pode ter no máximo ${MAX_CORPO_EMAIL.toLocaleString("pt-BR")} caracteres.`;
  return null;
}
