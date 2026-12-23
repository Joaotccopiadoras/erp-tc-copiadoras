import { useMutation, useQueryClient } from "@tanstack/react-query";
import { movimentarEstoque, movimentarEstoqueLote, type MovimentoEstoque } from "../api/movimentarEstoque";

/** Invalida tudo que mostra saldo depois de uma movimentação. */
export function useInvalidarEstoque() {
  const qc = useQueryClient();
  return () => {
    qc.invalidateQueries({ queryKey: ["estoque"] });
    qc.invalidateQueries({ queryKey: ["produtos"] });
  };
}

/** Um movimento pelo motor (transferência, entrada/saída/ajuste manual). */
export function useMovimentarEstoque() {
  const invalidar = useInvalidarEstoque();
  return useMutation({
    mutationFn: (mov: MovimentoEstoque) => movimentarEstoque(mov),
    onSuccess: invalidar,
  });
}

/** Vários movimentos numa transação (inventário). */
export function useMovimentarEstoqueLote() {
  const invalidar = useInvalidarEstoque();
  return useMutation({
    mutationFn: (movs: MovimentoEstoque[]) => movimentarEstoqueLote(movs),
    onSuccess: invalidar,
  });
}
