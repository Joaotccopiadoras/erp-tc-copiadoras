/**
 * Eventos que o ERP dispara para o n8n (Configurações > Gatilhos e Webhooks).
 * O valor é gravado em sistema_webhooks.evento; o rótulo é o que aparece na tela.
 * Eventos "osr_*" são chamados pelas Edge Functions com assinatura HMAC.
 * Eventos com "email" têm modelo de e-mail editável (botão na linha do gatilho).
 */
/** Variável de um modelo de e-mail: escrita como {{chave}} no assunto ou no corpo. */
export interface VariavelEmail {
  chave: string;
  descricao: string;
}

export interface EventoWebhook {
  valor: string;
  rotulo: string;
  /** Automação de e-mail: modelo (assunto e corpo) configurável por empresa em sistema_email_templates. */
  email?: { variaveis: readonly VariavelEmail[] };
}

/** Variáveis do e-mail de conclusão da OSR (trocadas em fn_osr_preparar_notificacao). */
const VARIAVEIS_EMAIL_OSR: readonly VariavelEmail[] = [
  { chave: "cliente_nome", descricao: "Nome do cliente (fantasia ou razão social)" },
  { chave: "ordem_numero", descricao: "Número da OSR (ex.: OSR-000123)" },
  { chave: "data_conclusao", descricao: "Data de conclusão (DD/MM/AAAA)" },
  { chave: "bloco_entregues", descricao: "Lista dos itens entregues, com série e garantia (some se não houver)" },
  { chave: "bloco_descartados", descricao: "Lista dos itens descartados, com o motivo (some se não houver)" },
  { chave: "linha_comprovante", descricao: "Aviso do comprovante de entrega (só quando ele for incluído)" },
  { chave: "empresa_nome", descricao: "Nome da sua empresa" },
];

export const EVENTOS_WEBHOOK: readonly EventoWebhook[] = [
  { valor: "exportacao_relatorio", rotulo: "Exportação assíncrona de relatórios (PDF/Excel)" },
  { valor: "relatorio_financeiro", rotulo: "Exportar relatório financeiro em PDF (assíncrono)" },
  { valor: "nova_os_tecnica", rotulo: "Nova OS técnica aberta" },
  { valor: "os_tecnica_concluida", rotulo: "OS técnica concluída" },
  { valor: "nova_osg_grafica", rotulo: "Nova OS gráfica" },
  { valor: "osg_grafica_concluida", rotulo: "OS gráfica concluída" },
  { valor: "estoque_minimo", rotulo: "Alerta de estoque mínimo" },
  { valor: "osr_gerar_pdf", rotulo: "Recondicionamento: gerar PDF da OSR (n8n + Gotenberg)" },
  { valor: "osr_concluida", rotulo: "Recondicionamento: OSR concluída" },
  {
    valor: "osr_notificar_cliente_email",
    rotulo: "Recondicionamento: notificar cliente por e-mail",
    email: { variaveis: VARIAVEIS_EMAIL_OSR },
  },
];

export function eventoWebhook(valor: string): EventoWebhook | undefined {
  return EVENTOS_WEBHOOK.find((e) => e.valor === valor);
}

export function rotuloEventoWebhook(valor: string): string {
  return eventoWebhook(valor)?.rotulo ?? valor;
}

/** URL aceita pelo banco (sistema_webhooks_url_https_chk). */
export function urlWebhookValida(url: string): boolean {
  return /^https:\/\/\S+$/i.test(url.trim());
}
