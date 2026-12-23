import { db, sanitizarTermoBusca } from "@/shared/lib/supabase/db";
import type { BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type {
  AvaliacaoProduto,
  CodigoAlternativo,
  FiscalProduto,
  MaquinaProduto,
  ModeloCompativel,
  NotaIdentificacao,
  PayloadProduto,
  ProdutoFicha,
  RefNome,
  ResumoAvaliacoes,
} from "../model/ficha";
import { urlsAssinadasCatalogo } from "./midiaApi";

const COLUNAS_FICHA = `id, tenant_id, sku, nome, part_number, ean_gtin, tipo_item, condicao, unidade_medida,
  rendimento_qtd, rendimento_unidade, custo_base, preco_venda, estoque_minimo, ponto_pedido,
  publicar_marketplace, ativo, rastreia_serie, descricao_longa, custo_medio, ultimo_custo,
  imagem_path, imagem_thumb_path, modelo,
  marca:log_marcas!marca_fabricante_id(id, nome),
  categoria:log_categorias!categoria_id(id, nome),
  familia:log_familias!familia_id(id, nome),
  perfil:log_perfis!perfil_id(id, nome),
  fiscal:log_produtos_fiscal(ncm, cest, origem_mercadoria, unidade_tributavel, perfil_tributario),
  maquina:log_produtos_maquinas(ano_lancamento, tamanho_max_midia, velocidade_ppm, cor_mono, tipo_equipamento),
  codigos_alt:log_produtos_codigos_alt(codigo, tipo, observacao),
  compat:log_produto_compatibilidade(modelo:log_modelos_equipamento!modelo_id(id, nome, marca:log_marcas!marca_id(nome)))`;

type Linha = Record<string, unknown> & {
  marca: RefNome | null;
  categoria: RefNome | null;
  familia: RefNome | null;
  perfil: RefNome | null;
  fiscal: FiscalProduto | FiscalProduto[] | null;
  maquina: MaquinaProduto | MaquinaProduto[] | null;
  codigos_alt: CodigoAlternativo[] | null;
  compat: { modelo: { id: string; nome: string; marca: { nome: string } | null } | null }[] | null;
};

const num = (v: unknown) => Number(v ?? 0);
const numOuNull = (v: unknown) => (v === null || v === undefined ? null : Number(v));
/** Relação 1:1 pela PK pode vir como objeto ou lista de um item. */
const umOuNada = <T,>(v: T | T[] | null): T | null => (Array.isArray(v) ? (v[0] ?? null) : v);

/** Produto com satélites para a ficha (RLS do tenant). */
export async function carregarFichaProduto(id: string): Promise<ProdutoFicha> {
  const { data, error } = await db.from("log_produtos").select(COLUNAS_FICHA).eq("id", id).single();
  if (error) throw error;
  const l = data as unknown as Linha;
  const modelos: ModeloCompativel[] = (l.compat ?? [])
    .map((c) => c.modelo)
    .filter((m): m is NonNullable<typeof m> => !!m)
    .map((m) => ({ id: m.id, nome: m.nome, marca_nome: m.marca?.nome ?? null }))
    .sort((a, b) => `${a.marca_nome ?? ""} ${a.nome}`.localeCompare(`${b.marca_nome ?? ""} ${b.nome}`, "pt-BR"));
  const fiscal = umOuNada(l.fiscal);
  const maquina = umOuNada(l.maquina);
  return {
    id: l.id as string,
    tenant_id: l.tenant_id as string,
    sku: (l.sku as string) ?? null,
    nome: l.nome as string,
    part_number: (l.part_number as string) ?? null,
    ean_gtin: (l.ean_gtin as string) ?? null,
    tipo_item: (l.tipo_item as ProdutoFicha["tipo_item"]) ?? null,
    condicao: (l.condicao as ProdutoFicha["condicao"]) ?? null,
    unidade_medida: (l.unidade_medida as string) || "un",
    rendimento_qtd: numOuNull(l.rendimento_qtd),
    rendimento_unidade: (l.rendimento_unidade as string) ?? null,
    marca: l.marca,
    categoria: l.categoria,
    familia: l.familia,
    perfil: l.perfil,
    custo_base: num(l.custo_base),
    preco_venda: num(l.preco_venda),
    estoque_minimo: num(l.estoque_minimo),
    ponto_pedido: num(l.ponto_pedido),
    publicar_marketplace: !!l.publicar_marketplace,
    ativo: l.ativo !== false,
    rastreia_serie: !!l.rastreia_serie,
    descricao_longa: (l.descricao_longa as string) ?? null,
    custo_medio: num(l.custo_medio),
    ultimo_custo: num(l.ultimo_custo),
    imagem_path: (l.imagem_path as string) ?? null,
    imagem_thumb_path: (l.imagem_thumb_path as string) ?? null,
    modelo_legado: (l.modelo as string) ?? null,
    fiscal: fiscal ? { ...fiscal, origem_mercadoria: numOuNull(fiscal.origem_mercadoria) } : null,
    maquina: maquina
      ? { ...maquina, ano_lancamento: numOuNull(maquina.ano_lancamento), velocidade_ppm: numOuNull(maquina.velocidade_ppm) }
      : null,
    codigos_alt: (l.codigos_alt ?? []).sort((a, b) => a.codigo.localeCompare(b.codigo, "pt-BR")),
    modelos,
  };
}

/** Cria ou atualiza o produto com satélites numa transação (fn_log_produto_salvar). */
export async function salvarProduto(payload: PayloadProduto): Promise<{ id: string; criado: boolean }> {
  const { data, error } = await db.rpc("fn_log_produto_salvar", { p_produto: payload });
  if (error) throw error;
  return data as { id: string; criado: boolean };
}

/** O usuário logado é administrador do tenant (exclusão de resenhas/notas de outros). */
export async function usuarioEhAdmin(): Promise<boolean> {
  const { data, error } = await db.rpc("fn_is_admin_atual");
  if (error) return false;
  return data === true;
}

// ── Resenhas de qualidade ────────────────────────────────────────────────

/** Resenhas do produto, 15 por página, mais recentes primeiro; busca em comentário, aspecto e lote. */
export function buscarAvaliacoesProduto(produtoId: string): BuscaPaginada<AvaliacaoProduto> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("log_produtos_avaliacoes")
      .select("id, nota, aspecto, lote, comentario, recomendado, criado_em, criado_por", { count: "exact" })
      .eq("produto_id", produtoId)
      .order("criado_em", { ascending: false })
      .order("id")
      .range(from, to);
    const t = sanitizarTermoBusca(termo);
    if (t) q = q.or(`comentario.ilike.%${t}%,aspecto.ilike.%${t}%,lote.ilike.%${t}%`);
    const { data, count, error } = await q;
    if (error) throw error;
    return {
      rows: ((data ?? []) as AvaliacaoProduto[]).map((a) => ({ ...a, nota: Number(a.nota) })),
      total: count ?? 0,
    };
  };
}

/** Média, distribuição e % de recomendação (só as notas: poucas colunas, sem paginação de tela). */
export async function resumirAvaliacoesProduto(produtoId: string): Promise<ResumoAvaliacoes> {
  const { data, error } = await db.from("log_produtos_avaliacoes").select("nota, recomendado").eq("produto_id", produtoId).limit(5000);
  if (error) throw error;
  const linhas = (data ?? []) as { nota: number; recomendado: boolean | null }[];
  const distribuicao = [0, 0, 0, 0, 0];
  let soma = 0;
  for (const l of linhas) {
    const n = Number(l.nota);
    if (n >= 1 && n <= 5) distribuicao[n - 1] += 1;
    soma += n;
  }
  const opinaram = linhas.filter((l) => l.recomendado !== null).length;
  return {
    media: linhas.length ? Math.round((soma / linhas.length) * 10) / 10 : null,
    total: linhas.length,
    distribuicao,
    recomendam: linhas.filter((l) => l.recomendado === true).length,
    opinaram,
  };
}

export interface NovaAvaliacao {
  produto_id: string;
  nota: number;
  aspecto: string | null;
  lote: string | null;
  comentario: string | null;
  recomendado: boolean | null;
}

export async function registrarAvaliacao(a: NovaAvaliacao): Promise<void> {
  const { error } = await db.from("log_produtos_avaliacoes").insert(a);
  if (error) throw error;
}

/** RLS: só o autor ou um administrador. */
export async function excluirAvaliacao(id: string): Promise<void> {
  const { error, count } = await db.from("log_produtos_avaliacoes").delete({ count: "exact" }).eq("id", id);
  if (error) throw error;
  if (count === 0) throw new Error("Só o autor ou um administrador pode excluir esta resenha.");
}

// ── Notas de identificação técnica ───────────────────────────────────────

/** Notas do produto, 15 por página, com URL assinada das fotos; busca no texto. */
export function buscarNotasIdentificacao(produtoId: string): BuscaPaginada<NotaIdentificacao> {
  return async ({ termo, from, to }) => {
    let q = db
      .from("log_produtos_identificacao")
      .select("id, nota, foto_path, criado_em, criado_por", { count: "exact" })
      .eq("produto_id", produtoId)
      .order("criado_em", { ascending: false })
      .order("id")
      .range(from, to);
    const t = sanitizarTermoBusca(termo);
    if (t) q = q.ilike("nota", `%${t}%`);
    const { data, count, error } = await q;
    if (error) throw error;
    const linhas = (data ?? []) as Omit<NotaIdentificacao, "fotoUrl">[];
    const urls = await urlsAssinadasCatalogo(linhas.map((l) => l.foto_path));
    return {
      rows: linhas.map((l) => ({ ...l, fotoUrl: l.foto_path ? (urls.get(l.foto_path) ?? null) : null })),
      total: count ?? 0,
    };
  };
}

export async function registrarNotaIdentificacao(n: { produto_id: string; nota: string; foto_path: string | null }): Promise<void> {
  const { error } = await db.from("log_produtos_identificacao").insert(n);
  if (error) throw error;
}

/**
 * Exclui a nota (RLS: autor ou administrador). A foto vai para a lixeira por
 * gatilho; devolve o caminho para quem chamou limpar o Storage.
 */
export async function excluirNotaIdentificacao(id: string): Promise<string | null> {
  const { data, error } = await db.from("log_produtos_identificacao").delete().eq("id", id).select("foto_path");
  if (error) throw error;
  const linhas = (data ?? []) as { foto_path: string | null }[];
  if (linhas.length === 0) throw new Error("Só o autor ou um administrador pode excluir esta nota.");
  return linhas[0].foto_path;
}
