import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { formatarQuantidade } from "@/entities/osr";
import { estornarConsumo, registrarConsumo, type ValorConsumo } from "../api/consumo";

export function useConsumoInsumo() {
  const queryClient = useQueryClient();
  // ["osr"] cobre insumos da OSR, custos, lotes da bancada e histórico do ativo
  const atualizar = () => queryClient.invalidateQueries({ queryKey: ["osr"] });

  const lancar = useMutation({
    mutationFn: ({ itemId, loteId, valor }: { itemId: string; loteId: string; valor: ValorConsumo }) =>
      registrarConsumo(itemId, loteId, valor),
    onSuccess: (c) => {
      toast({
        title: "Consumo lançado",
        description: `${formatarQuantidade(c.quantidade, c.unidade_medida)} · ${formatarMoeda(c.custo_total)}`,
      });
      atualizar();
    },
    onError: (e) =>
      toast({ title: "Não foi possível lançar o consumo", description: mensagemErro(e), variant: "destructive" }),
  });

  const estornar = useMutation({
    mutationFn: (consumoId: string) => estornarConsumo(consumoId),
    onSuccess: () => {
      toast({ title: "Consumo estornado", description: "O saldo voltou ao lote da bancada." });
      atualizar();
    },
    onError: (e) =>
      toast({ title: "Não foi possível estornar o consumo", description: mensagemErro(e), variant: "destructive" }),
  });

  return { lancar, estornar };
}
