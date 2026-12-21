import { db } from "@/shared/lib/supabase/db";
import { COLUNAS_LOCAL_ESTOQUE, type LocalEstoque } from "@/entities/local-estoque";

export interface LocalEstoqueForm {
  nome: string;
  codigo: string;
  descricao: string;
  permite_venda: boolean;
  padrao_entrada: boolean;
  padrao_osr: boolean;
}

/**
 * Cria (sem id) ou edita um local. tenant_id, ordem e auditoria vêm do servidor;
 * o padrão anterior de entrada/OSR é desmarcado pelo trigger. RLS: só admin.
 */
export async function salvarLocal(form: LocalEstoqueForm, id?: string): Promise<LocalEstoque> {
  const linha = {
    nome: form.nome.trim(),
    codigo: form.codigo.trim().toUpperCase() || null,
    descricao: form.descricao.trim() || null,
    permite_venda: form.permite_venda,
    padrao_entrada: form.padrao_entrada,
    padrao_osr: form.padrao_osr,
  };
  const q = id
    ? db.from("log_locais_estoque").update(linha).eq("id", id)
    : db.from("log_locais_estoque").insert(linha);
  const { data, error } = await q.select(COLUNAS_LOCAL_ESTOQUE).single();
  if (error) throw error;
  return data as LocalEstoque;
}
