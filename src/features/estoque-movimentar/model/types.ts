import type { ProdutoCatalogo } from "@/entities/produto";

/** O mínimo do produto que os diálogos de movimentação precisam. */
export type ProdutoMovimentavel = Pick<ProdutoCatalogo, "id" | "sku" | "nome" | "unidade_medida">;
