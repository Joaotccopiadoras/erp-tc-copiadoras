export interface FornecedorResumo {
  id: string;
  razao_social: string;
  nome_fantasia: string | null;
  cnpj_cpf: string | null;
  telefone: string | null;
  email: string | null;
  codigo_sequencial: number | null;
  is_transportadora: boolean | null;
}

export interface NovoFornecedor {
  razao_social: string;
  nome_fantasia?: string;
  cnpj_cpf?: string;
  telefone?: string;
  email?: string;
}

export function nomeFornecedor(f: Pick<FornecedorResumo, "nome_fantasia" | "razao_social"> | null | undefined): string {
  return f?.nome_fantasia?.trim() || f?.razao_social || "Sem fornecedor";
}
