import { parseDecimalBR } from "@/shared/lib/format";
import type {
  CodigoAlternativo,
  CondicaoProduto,
  ModeloCompativel,
  PayloadProduto,
  ProdutoFicha,
  RefNome,
  TipoItem,
} from "@/entities/produto";

/** Abas da ficha que têm campos do formulário (para apontar onde está o erro). */
export type AbaFormulario = "geral" | "codigos" | "maquina" | "fiscal";

/** Estado editável da ficha: números como texto (vírgula decimal pt-BR). */
export interface FormularioProduto {
  sku: string;
  nome: string;
  part_number: string;
  ean_gtin: string;
  tipo_item: TipoItem | "";
  condicao: CondicaoProduto | "";
  unidade_medida: string;
  rendimento_qtd: string;
  rendimento_unidade: string;
  marca: RefNome | null;
  categoria: RefNome | null;
  familia: RefNome | null;
  perfil: RefNome | null;
  custo_base: string;
  preco_venda: string;
  estoque_minimo: string;
  ponto_pedido: string;
  publicar_marketplace: boolean;
  ativo: boolean;
  rastreia_serie: boolean;
  descricao_longa: string;
  fiscal: { ncm: string; cest: string; origem_mercadoria: string; unidade_tributavel: string; perfil_tributario: string };
  maquina: { ano_lancamento: string; tamanho_max_midia: string; velocidade_ppm: string; cor_mono: "" | "COR" | "MONO"; tipo_equipamento: string };
  codigos_alt: CodigoAlternativo[];
  modelos: ModeloCompativel[];
}

const txt = (v: string | number | null | undefined) => (v === null || v === undefined ? "" : String(v));
/** Número para campo editável: vírgula decimal, sem separador de milhar. */
const numTxt = (v: number | null | undefined) => (v === null || v === undefined ? "" : String(v).replace(".", ","));

export const FORMULARIO_VAZIO: FormularioProduto = {
  sku: "",
  nome: "",
  part_number: "",
  ean_gtin: "",
  tipo_item: "",
  condicao: "",
  unidade_medida: "un",
  rendimento_qtd: "",
  rendimento_unidade: "",
  marca: null,
  categoria: null,
  familia: null,
  perfil: null,
  custo_base: "",
  preco_venda: "",
  estoque_minimo: "",
  ponto_pedido: "",
  publicar_marketplace: false,
  ativo: true,
  rastreia_serie: false,
  descricao_longa: "",
  fiscal: { ncm: "", cest: "", origem_mercadoria: "", unidade_tributavel: "", perfil_tributario: "" },
  maquina: { ano_lancamento: "", tamanho_max_midia: "", velocidade_ppm: "", cor_mono: "", tipo_equipamento: "" },
  codigos_alt: [],
  modelos: [],
};

export function formularioDaFicha(p: ProdutoFicha): FormularioProduto {
  return {
    sku: txt(p.sku),
    nome: p.nome,
    part_number: txt(p.part_number),
    ean_gtin: txt(p.ean_gtin),
    tipo_item: p.tipo_item ?? "",
    condicao: p.condicao ?? "",
    unidade_medida: p.unidade_medida || "un",
    rendimento_qtd: numTxt(p.rendimento_qtd),
    rendimento_unidade: txt(p.rendimento_unidade),
    marca: p.marca,
    categoria: p.categoria,
    familia: p.familia,
    perfil: p.perfil,
    custo_base: numTxt(p.custo_base),
    preco_venda: numTxt(p.preco_venda),
    estoque_minimo: numTxt(p.estoque_minimo),
    ponto_pedido: numTxt(p.ponto_pedido),
    publicar_marketplace: p.publicar_marketplace,
    ativo: p.ativo,
    rastreia_serie: p.rastreia_serie,
    descricao_longa: txt(p.descricao_longa),
    fiscal: {
      ncm: txt(p.fiscal?.ncm),
      cest: txt(p.fiscal?.cest),
      origem_mercadoria: txt(p.fiscal?.origem_mercadoria),
      unidade_tributavel: txt(p.fiscal?.unidade_tributavel),
      perfil_tributario: txt(p.fiscal?.perfil_tributario),
    },
    maquina: {
      ano_lancamento: txt(p.maquina?.ano_lancamento),
      tamanho_max_midia: txt(p.maquina?.tamanho_max_midia),
      velocidade_ppm: txt(p.maquina?.velocidade_ppm),
      cor_mono: p.maquina?.cor_mono ?? "",
      tipo_equipamento: txt(p.maquina?.tipo_equipamento),
    },
    codigos_alt: p.codigos_alt.map((c) => ({ ...c })),
    modelos: p.modelos.map((m) => ({ ...m })),
  };
}

export interface ErroFormulario {
  aba: AbaFormulario;
  mensagem: string;
}

const soDigitos = (v: string) => v.replace(/\D/g, "");
/** "33.000" (milhar pt-BR) → 33000; "15,5" ou "15.5" → 15.5. */
export function paraNumero(v: string): number {
  const t = v.trim();
  if (/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(t)) return Number(t.replace(/\./g, "").replace(",", "."));
  return parseDecimalBR(t);
}
const numeroValido = (v: string) => v.trim() === "" || /^\d{1,3}(\.\d{3})*(,\d+)?$|^\d+([.,]\d+)?$/.test(v.trim());
const inteiro = (v: string) => /^\d+$/.test(v.trim());

/** Mesmas regras do servidor e dos CHECKs, com a aba onde corrigir. */
export function validarFormulario(f: FormularioProduto): ErroFormulario[] {
  const erros: ErroFormulario[] = [];
  const geral = (mensagem: string) => erros.push({ aba: "geral", mensagem });

  if (!f.nome.trim()) geral("Informe o nome do produto.");
  else if (f.nome.trim().length > 200) geral("O nome pode ter no máximo 200 caracteres.");
  const ean = f.ean_gtin.replace(/\s/g, "");
  if (ean && !/^([0-9]{8}|[0-9]{12,14})$/.test(ean)) geral("EAN/GTIN deve ter 8, 12, 13 ou 14 dígitos.");

  const monetarios: [string, string][] = [
    [f.custo_base, "Custo base"],
    [f.preco_venda, "Preço de venda"],
    [f.estoque_minimo, "Estoque mínimo"],
    [f.ponto_pedido, "Ponto de pedido"],
  ];
  for (const [v, rotulo] of monetarios) if (!numeroValido(v)) geral(`${rotulo}: informe um número maior ou igual a zero.`);

  const temQtd = f.rendimento_qtd.trim() !== "";
  if (temQtd !== (f.rendimento_unidade !== "")) geral("Rendimento: informe a quantidade e a unidade juntas.");
  else if (temQtd && (!numeroValido(f.rendimento_qtd) || paraNumero(f.rendimento_qtd) <= 0))
    geral("Rendimento: a quantidade deve ser maior que zero.");

  const vistos = new Set<string>();
  for (const c of f.codigos_alt) {
    const chave = c.codigo.trim().toLowerCase();
    if (!chave) erros.push({ aba: "codigos", mensagem: "Há um código alternativo vazio." });
    else if (chave.length > 80) erros.push({ aba: "codigos", mensagem: `Código "${c.codigo}" passa de 80 caracteres.` });
    else if (vistos.has(chave)) erros.push({ aba: "codigos", mensagem: `Código "${c.codigo}" repetido.` });
    vistos.add(chave);
  }

  if (f.tipo_item === "MAQUINA") {
    const m = f.maquina;
    if (m.ano_lancamento && (!inteiro(m.ano_lancamento) || +m.ano_lancamento < 1950 || +m.ano_lancamento > 2100))
      erros.push({ aba: "maquina", mensagem: "Ano de lançamento entre 1950 e 2100." });
    if (m.velocidade_ppm && (!inteiro(m.velocidade_ppm) || +m.velocidade_ppm <= 0))
      erros.push({ aba: "maquina", mensagem: "Velocidade (ppm) deve ser um número inteiro maior que zero." });
  }

  const ncm = soDigitos(f.fiscal.ncm);
  const cest = soDigitos(f.fiscal.cest);
  if (ncm && ncm.length !== 8) erros.push({ aba: "fiscal", mensagem: "NCM deve ter 8 dígitos." });
  if (cest && cest.length !== 7) erros.push({ aba: "fiscal", mensagem: "CEST deve ter 7 dígitos." });
  return erros;
}

const ouNull = (v: string) => (v.trim() === "" ? null : v.trim());
const numOuZero = (v: string) => (v.trim() === "" ? 0 : paraNumero(v));

/**
 * Payload de fn_log_produto_salvar. Máquina: enviada só para tipo MAQUINA;
 * se o produto deixou de ser máquina e tinha especificações, envia null (remove).
 */
export function montarPayload(f: FormularioProduto, id: string | null, tinhaMaquina: boolean): PayloadProduto {
  const fi = f.fiscal;
  const temFiscal = [fi.ncm, fi.cest, fi.origem_mercadoria, fi.unidade_tributavel, fi.perfil_tributario].some((v) => v.trim() !== "");
  const m = f.maquina;
  const temMaquina = [m.ano_lancamento, m.tamanho_max_midia, m.velocidade_ppm, m.cor_mono, m.tipo_equipamento].some((v) => v.trim() !== "");

  const payload: PayloadProduto = {
    ...(id ? { id } : {}),
    sku: ouNull(f.sku),
    nome: f.nome.trim(),
    part_number: ouNull(f.part_number),
    ean_gtin: ouNull(f.ean_gtin.replace(/\s/g, "")),
    tipo_item: f.tipo_item || null,
    condicao: f.condicao || null,
    unidade_medida: f.unidade_medida || "un",
    rendimento_qtd: f.rendimento_qtd.trim() ? paraNumero(f.rendimento_qtd) : null,
    rendimento_unidade: f.rendimento_unidade || null,
    marca_fabricante_id: f.marca?.id ?? null,
    categoria_id: f.categoria?.id ?? null,
    familia_id: f.familia?.id ?? null,
    perfil_id: f.perfil?.id ?? null,
    custo_base: numOuZero(f.custo_base),
    preco_venda: numOuZero(f.preco_venda),
    estoque_minimo: numOuZero(f.estoque_minimo),
    ponto_pedido: numOuZero(f.ponto_pedido),
    publicar_marketplace: f.publicar_marketplace,
    ativo: f.ativo,
    rastreia_serie: f.rastreia_serie,
    descricao_longa: ouNull(f.descricao_longa),
    fiscal: temFiscal
      ? {
          ncm: ouNull(soDigitos(fi.ncm)),
          cest: ouNull(soDigitos(fi.cest)),
          origem_mercadoria: fi.origem_mercadoria === "" ? null : Number(fi.origem_mercadoria),
          unidade_tributavel: ouNull(fi.unidade_tributavel),
          perfil_tributario: ouNull(fi.perfil_tributario),
        }
      : null,
    codigos_alt: f.codigos_alt.map((c) => ({ codigo: c.codigo.trim(), tipo: c.tipo, observacao: c.observacao?.trim() || null })),
    modelos: f.modelos.map((x) => x.id),
  };

  if (f.tipo_item === "MAQUINA") {
    payload.maquina = temMaquina
      ? {
          ano_lancamento: m.ano_lancamento ? Number(m.ano_lancamento) : null,
          tamanho_max_midia: ouNull(m.tamanho_max_midia),
          velocidade_ppm: m.velocidade_ppm ? Number(m.velocidade_ppm) : null,
          cor_mono: m.cor_mono || null,
          tipo_equipamento: m.tipo_equipamento || null,
        }
      : null;
  } else if (tinhaMaquina) {
    payload.maquina = null;
  }
  return payload;
}
