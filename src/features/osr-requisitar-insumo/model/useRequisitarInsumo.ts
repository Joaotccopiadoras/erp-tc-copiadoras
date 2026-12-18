import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { requisitarInsumo, type RequisitarInsumoParams } from "../api/requisitarInsumo";

export function useRequisitarInsumo() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async (p: RequisitarInsumoParams) => {
      if (!p.produtoId) throw new Error("Selecione o insumo no catálogo.");
      if (!(p.quantidade > 0)) throw new Error("Informe a quantidade a requisitar.");
      return requisitarInsumo(p);
    },
    onSuccess: (r) => {
      toast({
        title: `Requisição enviada ao estoque (${r.documento_ref})`,
        description: `${r.produto} · quantidade ${String(r.quantidade).replace(".", ",")}`,
      });
      queryClient.invalidateQueries({ queryKey: ["osr"] });
      queryClient.invalidateQueries({ queryKey: ["requisicoes"] });
    },
    onError: (e) =>
      toast({ title: "Não foi possível requisitar o insumo", description: mensagemErro(e), variant: "destructive" }),
  });
}
