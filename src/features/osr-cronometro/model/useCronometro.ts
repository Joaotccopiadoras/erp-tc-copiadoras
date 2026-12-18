import { useMemo } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { listarApontamentosDaOrdem, type OsrApontamento } from "@/entities/osr";
import { iniciarCronometro, pausarCronometro } from "../api/cronometro";

/**
 * Apontamentos de todos os itens da OSR, agrupados por item.
 * Recarrega ao voltar para a aba (cronômetro iniciado em outro dispositivo).
 */
export function useApontamentosOrdem(ordemId: string) {
  const query = useQuery({
    queryKey: ["osr", "apontamentos", ordemId],
    queryFn: () => listarApontamentosDaOrdem(ordemId),
    refetchOnWindowFocus: true,
    staleTime: 15_000,
  });

  const porItem = useMemo(() => {
    const mapa: Record<string, OsrApontamento[]> = {};
    for (const a of query.data ?? []) (mapa[a.item_id] ??= []).push(a);
    return mapa;
  }, [query.data]);

  return { ...query, porItem };
}

export function useCronometroMutations() {
  const queryClient = useQueryClient();
  const aoFalhar = (e: unknown) =>
    toast({ title: "Não foi possível atualizar o cronômetro", description: mensagemErro(e), variant: "destructive" });
  // ["osr"] cobre apontamentos, detalhe (status do item) e custos
  const atualizar = () => queryClient.invalidateQueries({ queryKey: ["osr"] });

  const iniciar = useMutation({
    mutationFn: (itemId: string) => iniciarCronometro(itemId),
    onSuccess: atualizar,
    onError: aoFalhar,
  });

  const pausar = useMutation({
    mutationFn: ({ apontamentoId, observacao }: { apontamentoId: string; observacao: string }) =>
      pausarCronometro(apontamentoId, observacao),
    onSuccess: atualizar,
    onError: aoFalhar,
  });

  return { iniciar, pausar };
}
