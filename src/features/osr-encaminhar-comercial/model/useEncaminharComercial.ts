import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { gerarOrcamento, type ItemOrcamentoInput, type OpcoesOrcamento } from "../api/gerarOrcamento";

export function useEncaminharComercial(ordemId: string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ itens, opcoes }: { itens: ItemOrcamentoInput[]; opcoes: OpcoesOrcamento }) =>
      gerarOrcamento(ordemId, itens, opcoes),
    onSuccess: (r) => {
      toast({
        title: `Orçamento ${r.documento} criado no Comercial`,
        description: `${r.itens} item(ns) · ${formatarMoeda(r.valor_total)} · Origem ${r.documento_ref}. A OSR ficou "A Faturar".`,
      });
      qc.invalidateQueries({ queryKey: ["osr"] });
    },
    onError: (e) =>
      toast({ title: "Não foi possível gerar o orçamento", description: mensagemErro(e), variant: "destructive" }),
  });
}
