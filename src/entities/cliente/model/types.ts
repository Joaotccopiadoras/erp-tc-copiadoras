export interface ClienteResumo {
  id: string;
  razao_social: string;
  nome_fantasia: string | null;
  cnpj_cpf: string | null;
  codigo_sequencial: number | null;
}

/** Código de 4 dígitos usado no nº de série. 0000 = sem cliente / estoque próprio. */
export function formatarCodigoCliente(codigo: number | null | undefined): string {
  return String(codigo ?? 0).padStart(4, "0");
}

export function nomeCliente(c: Pick<ClienteResumo, "nome_fantasia" | "razao_social"> | null | undefined): string {
  return c?.nome_fantasia || c?.razao_social || "Sem cliente";
}
