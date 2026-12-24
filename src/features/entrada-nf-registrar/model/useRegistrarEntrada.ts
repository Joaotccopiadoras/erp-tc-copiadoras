import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { ehErroExcedente, registrarEntradaNf, type PayloadEntradaNf } from "@/entities/documento-entrada";

/** Grava a NF pela RPC atômica. O aviso de excedente (HINT) fica para a tela confirmar. */
export function useRegistrarEntrada() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: (payload: PayloadEntradaNf) => registrarEntradaNf(payload),
    onSuccess: (r) => {
      const partes = [
        `${r.itens.length} item(ns) em ${r.local.nome}, ${formatarMoeda(r.valor_total)}.`,
        r.regularizados > 0 ? `${r.regularizados} saldo(s) negativo(s) regularizado(s).` : null,
        r.locais_negativos.length > 0 ? `Atenção: ${r.locais_negativos.length} local(is) ainda negativo(s).` : null,
      ].filter(Boolean);
      toast({ title: `NF ${r.documento} lançada`, description: partes.join(" ") });
      ["produtos", "estoque", "pedidos-compra", "reposicao", "entradas"].forEach((k) =>
        queryClient.invalidateQueries({ queryKey: [k] }),
      );
    },
    onError: (e) => {
      if (ehErroExcedente(e)) return;
      toast({ title: "Não foi possível lançar a NF", description: mensagemErro(e), variant: "destructive" });
    },
  });
}
