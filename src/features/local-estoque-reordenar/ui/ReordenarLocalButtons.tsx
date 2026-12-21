import { useMutation, useQueryClient } from "@tanstack/react-query";
import { ArrowDown, ArrowUp } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import type { DirecaoOrdem, LocalEstoque } from "@/entities/local-estoque";
import { moverLocal } from "../api/moverLocal";

interface Props {
  local: LocalEstoque;
  /** Primeiro/último da lista completa (não só da página). */
  primeiro: boolean;
  ultimo: boolean;
  /** Com busca ativa a vizinhança não é a da lista: reordenação desligada. */
  desabilitado?: boolean;
}

export function ReordenarLocalButtons({ local, primeiro, ultimo, desabilitado }: Props) {
  const queryClient = useQueryClient();
  const mover = useMutation({
    mutationFn: (direcao: DirecaoOrdem) => moverLocal(local.id, direcao),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ["locais-estoque"] }),
    onError: (e) => toast({ title: "Não foi possível reordenar", description: mensagemErro(e), variant: "destructive" }),
  });

  return (
    <div className="flex gap-1">
      <Button
        size="icon"
        variant="outline"
        className="h-7 w-7"
        title="Subir"
        aria-label={`Subir ${local.nome}`}
        disabled={desabilitado || primeiro || mover.isPending}
        onClick={() => mover.mutate("CIMA")}
      >
        <ArrowUp className="w-3.5 h-3.5" />
      </Button>
      <Button
        size="icon"
        variant="outline"
        className="h-7 w-7"
        title="Descer"
        aria-label={`Descer ${local.nome}`}
        disabled={desabilitado || ultimo || mover.isPending}
        onClick={() => mover.mutate("BAIXO")}
      >
        <ArrowDown className="w-3.5 h-3.5" />
      </Button>
    </div>
  );
}
