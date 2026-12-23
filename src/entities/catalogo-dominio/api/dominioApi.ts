import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import { DOMINIOS, type DominioCatalogo, type ModeloEquipamento, type TipoDominio } from "../model/types";

/**
 * Marcas (papel fabricante do item), categorias, famílias ou perfis da empresa
 * (RLS por tenant), 15 por página, busca no servidor pelo nome. Só ativos.
 */
export function buscarDominio(tipo: TipoDominio): BuscaPaginada<DominioCatalogo> {
  return async ({ termo, from, to }) => {
    let q = db
      .from(DOMINIOS[tipo].tabela)
      .select("id, nome, ativo", { count: "exact" })
      .eq("ativo", true)
      .order("nome")
      .order("id")
      .range(from, to);
    if (tipo === "MARCA_FABRICANTE") q = q.eq("fabricante_item", true);
    const t = sanitizarTermoBusca(termo);
    if (t) q = q.ilike("nome", `%${t}%`);
    const { data, count, error } = await q;
    if (error) throw error;
    return { rows: (data ?? []) as DominioCatalogo[], total: count ?? 0 };
  };
}

const ehDuplicado = (e: unknown) => (e as { code?: string } | null)?.code === "23505";

/**
 * Cadastro rápido (RLS: insert no próprio tenant). Se o nome já existir
 * (índice único sem diferenciar maiúsculas/espaços), devolve o existente;
 * marca já cadastrada só como marca de equipamento passa a ser fabricante.
 */
export async function criarDominio(tipo: TipoDominio, nomeDigitado: string): Promise<DominioCatalogo> {
  const nome = nomeDigitado.trim().replace(/\s+/g, " ");
  if (nome.length < 1 || nome.length > 80) throw new Error("Informe um nome com até 80 caracteres.");
  const tabela = DOMINIOS[tipo].tabela;
  const linha: Record<string, string | boolean> = tipo === "MARCA_FABRICANTE" ? { nome, fabricante_item: true } : { nome };
  const { data, error } = await db.from(tabela).insert(linha).select("id, nome, ativo").single();
  if (!error) return data as DominioCatalogo;
  if (!ehDuplicado(error)) throw error;

  const existente = await db.from(tabela).select("id, nome, ativo").ilike("nome", sanitizarTermoBusca(nome)).limit(1).maybeSingle();
  if (existente.error || !existente.data) throw error;
  const item = existente.data as DominioCatalogo;
  const ajuste: Record<string, boolean> = {};
  if (!item.ativo) ajuste.ativo = true;
  if (tipo === "MARCA_FABRICANTE") ajuste.fabricante_item = true;
  if (Object.keys(ajuste).length > 0) {
    const upd = await db.from(tabela).update(ajuste).eq("id", item.id);
    if (upd.error) throw upd.error;
  }
  return { ...item, ativo: true };
}

type LinhaModelo = { id: string; nome: string; codigo: string | null; marca_id: string | null; marca: { nome: string } | null };

const normalizarModelo = (m: LinhaModelo): ModeloEquipamento => ({
  id: m.id,
  nome: m.nome,
  codigo: m.codigo,
  marca_id: m.marca_id,
  marca_nome: m.marca?.nome ?? null,
});

/** Modelos de equipamento ativos, 15 por página; busca por nome ou código. */
export const buscarModelosEquipamento: BuscaPaginada<ModeloEquipamento> = async ({ termo, from, to }) => {
  let q = db
    .from("log_modelos_equipamento")
    .select("id, nome, codigo, marca_id, marca:log_marcas!marca_id(nome)", { count: "exact" })
    .eq("ativo", true)
    .order("nome")
    .order("id")
    .range(from, to);
  const t = sanitizarTermoBusca(termo);
  if (t) q = q.or(`nome.ilike.%${t}%,codigo.ilike.%${t}%`);
  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: ((data ?? []) as unknown as LinhaModelo[]).map(normalizarModelo), total: count ?? 0 };
};

/**
 * Cadastro rápido de modelo. "Ricoh MP 4055" com a marca escolhida grava
 * nome "MP 4055"; duplicado (mesma marca e nome) devolve o existente.
 */
export async function criarModeloEquipamento(nomeDigitado: string, marca: DominioCatalogo | null): Promise<ModeloEquipamento> {
  let nome = nomeDigitado.trim().replace(/\s+/g, " ");
  if (marca && nome.toLowerCase().startsWith(marca.nome.toLowerCase() + " ")) nome = nome.slice(marca.nome.length + 1).trim();
  if (nome.length < 1 || nome.length > 120) throw new Error("Informe um nome de modelo com até 120 caracteres.");
  const colunas = "id, nome, codigo, marca_id, marca:log_marcas!marca_id(nome)";
  const { data, error } = await db
    .from("log_modelos_equipamento")
    .insert({ nome, marca_id: marca?.id ?? null })
    .select(colunas)
    .single();
  if (!error) {
    if (marca) await marcarMarcaEquipamento(marca.id);
    return normalizarModelo(data as unknown as LinhaModelo);
  }
  if (!ehDuplicado(error)) throw error;
  let q = db.from("log_modelos_equipamento").select(colunas).ilike("nome", sanitizarTermoBusca(nome)).limit(1);
  q = marca ? q.eq("marca_id", marca.id) : q.is("marca_id", null);
  const existente = await q.maybeSingle();
  if (existente.error || !existente.data) throw error;
  return normalizarModelo(existente.data as unknown as LinhaModelo);
}

/** Marca usada em modelo passa a ter o papel de marca de equipamento (sem bloquear se falhar). */
async function marcarMarcaEquipamento(marcaId: string): Promise<void> {
  await db.from("log_marcas").update({ marca_equipamento: true }).eq("id", marcaId).eq("marca_equipamento", false);
}

/** Todas as marcas ativas (para escolher a marca de um modelo novo), 15 por página. */
export const buscarMarcasEquipamento: BuscaPaginada<DominioCatalogo> = async ({ termo, from, to }) => {
  let q = db.from("log_marcas").select("id, nome, ativo", { count: "exact" }).eq("ativo", true).order("nome").order("id").range(from, to);
  const t = sanitizarTermoBusca(termo);
  if (t) q = q.ilike("nome", `%${t}%`);
  const { data, count, error } = await q;
  if (error) throw error;
  return { rows: (data ?? []) as DominioCatalogo[], total: count ?? 0 };
};
