import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { validarNcm, type Ncm, type NcmEntrada } from "../model/types";

const COLUNAS = "id, codigo, grupo, descricao, cest_padrao, ativo";

/**
 * NCMs da empresa (RLS por tenant), 15 por página, ordem por código. Busca por
 * código (aceita "8443.31.13"), grupo ou descrição, no servidor.
 */
export function buscarNcms(incluirInativos: boolean): BuscaPaginada<Ncm> {
  return async ({ termo, from, to }) => {
    let q = db.from("log_ncms").select(COLUNAS, { count: "exact" }).order("codigo").range(from, to);
    if (!incluirInativos) q = q.eq("ativo", true);
    const t = termo.trim();
    if (/^[\d.\s-]+$/.test(t)) {
      const digitos = t.replace(/\D/g, "");
      if (digitos) q = q.ilike("codigo", `${digitos}%`);
    } else {
      const s = sanitizarTermoBusca(t);
      if (s) q = q.or(`grupo.ilike.%${s}%,descricao.ilike.%${s}%`);
    }
    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as Ncm[], total: count ?? 0 };
  };
}

/** NCM do catálogo pelo código (para mostrar o grupo do NCM do produto). */
export async function buscarNcmPorCodigo(codigo: string): Promise<Ncm | null> {
  const d = codigo.replace(/\D/g, "");
  if (d.length !== 8) return null;
  const { data, error } = await db.from("log_ncms").select(COLUNAS).eq("codigo", d).maybeSingle();
  if (error) throw error;
  return (data as Ncm | null) ?? null;
}

const normalizar = (e: NcmEntrada): NcmEntrada => ({
  codigo: e.codigo.replace(/\D/g, ""),
  grupo: e.grupo.trim().replace(/\s+/g, " "),
  descricao: e.descricao?.trim() || null,
  cest_padrao: e.cest_padrao?.replace(/\D/g, "") || null,
});

function traduzir(e: unknown): never {
  if ((e as { code?: string } | null)?.code === "23505") throw new Error("Este NCM já está no catálogo da empresa.");
  throw e;
}

export async function criarNcm(entrada: NcmEntrada): Promise<Ncm> {
  const e = normalizar(entrada);
  const erro = validarNcm(e);
  if (erro) throw new Error(erro);
  const { data, error } = await db.from("log_ncms").insert(e).select(COLUNAS).single();
  if (error) traduzir(error);
  return data as Ncm;
}

/** Edita grupo, descrição e CEST padrão (o código não muda). */
export async function atualizarNcm(id: string, entrada: NcmEntrada): Promise<Ncm> {
  const e = normalizar(entrada);
  const erro = validarNcm(e);
  if (erro) throw new Error(erro);
  const { data, error } = await db
    .from("log_ncms")
    .update({ grupo: e.grupo, descricao: e.descricao, cest_padrao: e.cest_padrao })
    .eq("id", id)
    .select(COLUNAS)
    .single();
  if (error) traduzir(error);
  return data as Ncm;
}

/** Inativa ou reativa (produtos que já usam o NCM não mudam). */
export async function definirNcmAtivo(id: string, ativo: boolean): Promise<void> {
  const { error } = await db.from("log_ncms").update({ ativo }).eq("id", id);
  if (error) throw error;
}
