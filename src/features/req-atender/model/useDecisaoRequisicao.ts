import { useMutation, useQueryClient } from "@tanstack/react-query";
import { alterarStatusRequisicao, atenderRequisicao, type StatusDecisao } from "../api/decidirRequisicao";

/** Decisões do estoquista; atualizam o painel de requisições e as telas da OSR (bancada/insumos). */
export function useDecisaoRequisicao() {
  const queryClient = useQueryClient();
  const invalidar = () => {
    queryClient.invalidateQueries({ queryKey: ["requisicoes"] });
    queryClient.invalidateQueries({ queryKey: ["osr"] });
  };

  const atender = useMutation({
    mutationFn: (reqId: string) => atenderRequisicao(reqId),
    onSuccess: invalidar,
  });
  const alterarStatus = useMutation({
    mutationFn: (p: { reqId: string; status: StatusDecisao; motivo: string | null }) =>
      alterarStatusRequisicao(p.reqId, p.status, p.motivo),
    onSuccess: invalidar,
  });

  return { atender, alterarStatus };
}
