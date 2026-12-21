import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { atualizarOrdem } from "@/entities/osr";

/** Liga (ou desliga, com null) a OSR a uma OST. Permitido também depois da conclusão. */
export function useVincularOst() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ ordemId, ostId }: { ordemId: string; ostId: string | null }) => atualizarOrdem(ordemId, { ost_id: ostId }),
    onSuccess: (_r, { ostId }) => {
      toast({ title: ostId ? "OST vinculada à OSR" : "Vínculo com a OST removido" });
      qc.invalidateQueries({ queryKey: ["osr"] });
    },
    onError: (e) => toast({ title: "Não foi possível alterar a OST", description: mensagemErro(e), variant: "destructive" }),
  });
}
