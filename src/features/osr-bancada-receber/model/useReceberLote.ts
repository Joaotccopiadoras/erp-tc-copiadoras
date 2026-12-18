import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { formatarQuantidade, type UnidadeMedida } from "@/entities/osr";
import { receberLote } from "../api/receberLote";

export function useReceberLote() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (p: { requisicaoId: string; quantidadeConsumo: number; unidade: UnidadeMedida }) => {
      if (!(p.quantidadeConsumo > 0)) throw new Error("Informe a quantidade em unidade de consumo.");
      return receberLote(p.requisicaoId, p.quantidadeConsumo, p.unidade);
    },
    onSuccess: (lote) => {
      toast({
        title: "Insumo recebido na bancada",
        description: `Lote de ${formatarQuantidade(lote.quantidade_inicial, lote.unidade_medida)} aberto.`,
      });
      // ["osr"] cobre bancada, requisições de insumo da OSR e modal de lotes
      queryClient.invalidateQueries({ queryKey: ["osr"] });
    },
    onError: (e) =>
      toast({ title: "Não foi possível receber o insumo", description: mensagemErro(e), variant: "destructive" }),
  });
}
