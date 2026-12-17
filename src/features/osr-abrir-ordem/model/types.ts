import type {
  OrigemCarcaca,
  OsrAtivo,
  OsrDefeito,
  OsrPrioridade,
  PrimeiroRecondicionamento,
  PropriedadeCarcaca,
  TipoItem,
} from "@/entities/osr";
import type { ProdutoResumo } from "@/entities/produto";
import type { ClienteResumo } from "@/entities/cliente";

/** Cliente de origem do item: herda o cabeçalho, interno/TC (0000) ou cliente específico. */
export type ClienteOrigemItem =
  | { modo: "herdar" }
  | { modo: "interno" }
  | { modo: "cliente"; cliente: ClienteResumo };

/** Item em edição no formulário de abertura. */
export interface ItemRascunho {
  chave: string;
  /** Ativo já cadastrado (reincidência) — quando presente, os campos de ativo novo são ignorados. */
  ativoExistente: OsrAtivo | null;
  /** Recondicionamentos já concluídos do ativo existente (null = carregando / não se aplica). */
  recondicionamentosAnteriores: number | null;
  tipoItem: TipoItem;
  primeiroRecondicionamento: PrimeiroRecondicionamento;
  clienteOrigem: ClienteOrigemItem;
  produto: ProdutoResumo | null;
  descricao: string;
  origemCarcaca: OrigemCarcaca;
  /** Dono da carcaça; independente do cliente de origem. */
  propriedadeCarcaca: PropriedadeCarcaca;
  numeroSerieOriginal: string;
  patrimonio: string;
  defeito: OsrDefeito | null;
  defeitoRelatado: string;
  gerarNumeroSerie: boolean;
}

export interface AbrirOsrInput {
  clienteId: string | null;
  tecnicoId: string | null;
  prioridade: OsrPrioridade;
  observacoes: string;
  requisicaoId: string | null;
  itens: ItemRascunho[];
}

export function novoItemRascunho(parcial: Partial<ItemRascunho> = {}): ItemRascunho {
  return {
    chave: crypto.randomUUID(),
    ativoExistente: null,
    recondicionamentosAnteriores: null,
    tipoItem: "Suprimento",
    primeiroRecondicionamento: "INDEFINIDO",
    clienteOrigem: { modo: "herdar" },
    produto: null,
    descricao: "",
    origemCarcaca: "OR",
    propriedadeCarcaca: "EMPRESA",
    numeroSerieOriginal: "",
    patrimonio: "",
    defeito: null,
    defeitoRelatado: "",
    gerarNumeroSerie: true,
    ...parcial,
  };
}

/** Limite de itens gerados automaticamente a partir da quantidade da requisição. */
export const MAX_ITENS_REQUISICAO = 50;

/** Resolve o cliente de origem do item (null = interno / TC 0000). */
export function resolverClienteOrigem(item: ItemRascunho, clienteCabecalhoId: string | null): string | null {
  switch (item.clienteOrigem.modo) {
    case "herdar":
      return clienteCabecalhoId;
    case "interno":
      return null;
    case "cliente":
      return item.clienteOrigem.cliente.id;
  }
}

/** Prévia do trecho variável do nº de série: sigla do técnico + código do cliente + MMAA (fuso de Belém). */
export function prefixoSeriePrevia(siglaTecnico: string | null | undefined, codigoCliente: number | null | undefined): string {
  const mmaa = new Intl.DateTimeFormat("pt-BR", { month: "2-digit", year: "2-digit", timeZone: "America/Belem" })
    .format(new Date())
    .replace("/", "");
  return `${siglaTecnico ?? "??"}${String(codigoCliente ?? 0).padStart(4, "0")}${mmaa}`;
}
