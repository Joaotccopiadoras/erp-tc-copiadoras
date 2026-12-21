import { useMutation, useQueryClient } from "@tanstack/react-query";
import { criarRequisicao, type NovaRequisicaoInput } from "../api/criarRequisicao";

export function useNovaRequisicao() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: (input: NovaRequisicaoInput) => criarRequisicao(input),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["requisicoes"] });
      // Requisições de recondicionamento aparecem em Recondicionamento > Demandas
      queryClient.invalidateQueries({ queryKey: ["osr"] });
    },
  });
}
