import { db } from "@/shared/lib/supabase/db";
import { STATUS_REQ_PENDENTE } from "@/entities/requisicao";

export interface NovaRequisicaoInput {
  setor: string;
  colaborador: string;
  /** Produto do catálogo; null = item não cadastrado (texto livre). */
  produtoId: string | null;
  produtoTexto: string;
  quantidade: number;
  motivo: string;
  prioridade: string;
}

/** Grava a requisição como "Pendente" para o estoquista decidir. */
export async function criarRequisicao(input: NovaRequisicaoInput): Promise<void> {
  const { error } = await db.from("log_requisicoes").insert({
    setor_solicitante: input.setor,
    colaborador_nome: input.colaborador.trim(),
    produto_id: input.produtoId,
    produto_texto: input.produtoTexto.trim(),
    quantidade: input.quantidade,
    motivo_aplicacao: input.motivo,
    prioridade: input.prioridade,
    status: STATUS_REQ_PENDENTE,
  });
  if (error) throw error;
}
