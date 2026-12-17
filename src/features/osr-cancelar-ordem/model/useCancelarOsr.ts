import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { MIN_MOTIVO_CANCELAMENTO, formatarNumeroOsr } from "@/entities/osr";
import { cancelarOrdemOsr } from "../api/cancelarOrdem";

export function useCancelarOsr() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async ({ ordemId, motivo }: { ordemId: string; motivo: string }) => {
      if (motivo.trim().length < MIN_MOTIVO_CANCELAMENTO) {
        throw new Error(`Informe o motivo do cancelamento (mínimo de ${MIN_MOTIVO_CANCELAMENTO} caracteres).`);
      }
      return cancelarOrdemOsr(ordemId, motivo.trim());
    },
    onSuccess: (r) => {
      const partes = [
        r.ativos_liberados > 0 ? `${r.ativos_liberados} ativo(s) voltaram a ficar disponíveis.` : null,
        r.requisicao_reaberta ? "A requisição de origem voltou para Pendente." : null,
      ].filter(Boolean);
      toast({ title: `${formatarNumeroOsr(r.numero_osr)} cancelada`, description: partes.join(" ") || undefined });
      // ["osr"] cobre painel, detalhe e demandas (requisições)
      queryClient.invalidateQueries({ queryKey: ["osr"] });
      queryClient.invalidateQueries({ queryKey: ["requisicoes"] });
    },
    onError: (e) =>
      toast({ title: "Não foi possível cancelar a OSR", description: mensagemErro(e), variant: "destructive" }),
  });
}
