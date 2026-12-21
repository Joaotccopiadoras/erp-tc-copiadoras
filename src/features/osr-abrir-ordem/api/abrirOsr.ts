import { db } from "@/shared/lib/supabase/db";
import { resolverClienteOrigem, type AbrirOsrInput, type ItemRascunho } from "../model/types";

export interface OsrCriada {
  id: string;
  numero_osr: number;
}

/** Converte os itens do formulário no payload de public.fn_osr_inserir_itens. */
export function mapearItensRpc(itens: ItemRascunho[], clienteCabecalhoId: string | null) {
  return itens.map((i) =>
    i.ativoExistente
      ? {
          ativo_id: i.ativoExistente.id,
          defeito_id: i.defeito?.id ?? null,
          defeito_relatado: i.defeitoRelatado,
          gerar_numero_serie: i.gerarNumeroSerie && !i.ativoExistente.numero_serie,
          // reincidência: o servidor força 'NÃO'
        }
      : {
          produto_id: i.produto?.id ?? null,
          descricao: i.produto ? i.produto.nome : i.descricao,
          tipo_item: i.tipoItem,
          // chave sempre presente: null = interno / TC (0000)
          cliente_origem_id: resolverClienteOrigem(i, clienteCabecalhoId),
          primeiro_recondicionamento: i.primeiroRecondicionamento,
          origem_carcaca: i.origemCarcaca,
          propriedade_carcaca: i.propriedadeCarcaca,
          numero_serie_original: i.numeroSerieOriginal,
          patrimonio: i.patrimonio,
          defeito_id: i.defeito?.id ?? null,
          defeito_relatado: i.defeitoRelatado,
          gerar_numero_serie: i.gerarNumeroSerie,
        },
  );
}

/** Abertura atômica no servidor (public.fn_osr_abrir_ordem). */
export async function abrirOsr(input: AbrirOsrInput): Promise<OsrCriada> {
  const { data, error } = await db.rpc("fn_osr_abrir_ordem", {
    p_ordem: {
      cliente_id: input.clienteId,
      tecnico_id: input.tecnicoId,
      // Prioridade saiu da interface; o banco continua recebendo o padrão
      prioridade: "Normal",
      observacoes: input.observacoes,
      requisicao_id: input.requisicaoId,
      ost_id: input.ostId,
    },
    p_itens: mapearItensRpc(input.itens, input.clienteId),
  });
  if (error) throw error;
  return data as OsrCriada;
}
