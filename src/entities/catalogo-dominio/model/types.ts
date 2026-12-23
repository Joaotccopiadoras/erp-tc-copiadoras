/** Domínios de classificação do catálogo (Logística F1/E1). */
export type TipoDominio = "MARCA_FABRICANTE" | "CATEGORIA" | "FAMILIA" | "PERFIL";

export interface DominioCatalogo {
  id: string;
  nome: string;
  ativo: boolean;
}

export const DOMINIOS: Record<TipoDominio, { tabela: string; singular: string; plural: string }> = {
  MARCA_FABRICANTE: { tabela: "log_marcas", singular: "Marca / fabricante", plural: "Marcas / fabricantes" },
  CATEGORIA: { tabela: "log_categorias", singular: "Categoria", plural: "Categorias" },
  FAMILIA: { tabela: "log_familias", singular: "Família", plural: "Famílias" },
  PERFIL: { tabela: "log_perfis", singular: "Perfil", plural: "Perfis" },
};
