/** OST (Ordem de Serviço Técnico, srv_ordens_servico) resumida para busca e vínculo. */
export interface OstResumo {
  id: string;
  numero_os: number;
  cliente_id: string | null;
  cliente_nome: string | null;
  equipamento: string;
  numero_serie: string | null;
  equipamento_id: string | null;
  status: string | null;
  data_abertura: string | null;
  cliente: {
    id: string;
    razao_social: string;
    nome_fantasia: string | null;
    cnpj_cpf: string | null;
    codigo_sequencial: number | null;
  } | null;
}

/** "OST 0042" (mesmo preenchimento de 4 dígitos da tela de Ordens de Serviço). */
export function formatarNumeroOst(numero: number | null | undefined): string {
  return `OST ${String(numero ?? 0).padStart(4, "0")}`;
}
