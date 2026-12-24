import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { FornecedorResumo, NovoFornecedor } from "../model/types";

const COLUNAS = "id, razao_social, nome_fantasia, cnpj_cpf, telefone, email, codigo_sequencial, is_transportadora";

/** Fornecedores da empresa (RLS por tenant), 15 por página, busca no servidor. */
export const buscarFornecedoresPaginado: BuscaPaginada<FornecedorResumo> = async ({ termo, from, to }) => {
  let q = db
    .from("log_fornecedores")
    .select(COLUNAS, { count: "exact" })
    .order("razao_social")
    .order("id")
    .range(from, to);

  const t = sanitizarTermoBusca(termo);
  if (t) {
    const filtros = [`razao_social.ilike.%${t}%`, `nome_fantasia.ilike.%${t}%`, `cnpj_cpf.ilike.%${t}%`];
    const digitos = t.replace(/\D/g, "");
    if (digitos.length >= 4 && digitos !== t) filtros.push(`cnpj_cpf.ilike.%${digitos}%`);
    if (/^\d{1,6}$/.test(t)) filtros.push(`codigo_sequencial.eq.${parseInt(t, 10)}`);
    q = q.or(filtros.join(","));
  }

  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as FornecedorResumo[], total: count ?? 0 };
};

/** Fornecedor pelo CNPJ/CPF (só dígitos ou formatado), ex.: emitente do XML da NF-e. */
export async function buscarFornecedorPorDocumento(documento: string): Promise<FornecedorResumo | null> {
  const digitos = documento.replace(/\D/g, "");
  if (digitos.length < 11) return null;
  const formatado =
    digitos.length === 14
      ? digitos.replace(/^(\d{2})(\d{3})(\d{3})(\d{4})(\d{2})$/, "$1.$2.$3/$4-$5")
      : digitos.replace(/^(\d{3})(\d{3})(\d{3})(\d{2})$/, "$1.$2.$3-$4");
  const { data, error } = await db
    .from("log_fornecedores")
    .select(COLUNAS)
    .in("cnpj_cpf", [digitos, formatado])
    .limit(1);
  if (error) throw error;
  return ((data ?? [])[0] as FornecedorResumo | undefined) ?? null;
}

/** Cadastro rápido (dados completos continuam na tela de Fornecedores). */
export async function criarFornecedorRapido(novo: NovoFornecedor): Promise<FornecedorResumo> {
  const razao = novo.razao_social.trim();
  if (razao.length < 2) throw new Error("Informe a razão social do fornecedor.");
  const limpo = (v?: string) => v?.trim() || null;
  const { data, error } = await db
    .from("log_fornecedores")
    .insert({
      razao_social: razao,
      nome_fantasia: limpo(novo.nome_fantasia),
      cnpj_cpf: limpo(novo.cnpj_cpf),
      telefone: limpo(novo.telefone),
      email: limpo(novo.email),
    })
    .select(COLUNAS)
    .single();
  if (error) throw error;
  return data as FornecedorResumo;
}
