import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { Loader2, Power, PowerOff } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import {
  AlertDialog,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/shared/components/ui/alert-dialog";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import type { LocalEstoque } from "@/entities/local-estoque";
import { alternarAtivoLocal } from "../api/alternarAtivoLocal";

/** Ativa/inativa um local com confirmação. Local com saldo não é excluído: é inativado aqui. */
export function AlternarAtivoLocalButton({ local }: { local: LocalEstoque }) {
  const queryClient = useQueryClient();
  const [aberto, setAberto] = useState(false);
  const novoAtivo = !local.ativo;
  const padrao = local.padrao_entrada || local.padrao_osr;

  const mutacao = useMutation({
    mutationFn: () => alternarAtivoLocal(local.id, novoAtivo),
    onSuccess: () => {
      toast({ title: novoAtivo ? "Local ativado" : "Local inativado", description: local.nome });
      queryClient.invalidateQueries({ queryKey: ["locais-estoque"] });
      setAberto(false);
    },
    onError: (e) =>
      toast({
        title: novoAtivo ? "Não foi possível ativar o local" : "Não foi possível inativar o local",
        description: mensagemErro(e),
        variant: "destructive",
      }),
  });

  return (
    <>
      <Button
        size="sm"
        variant="ghost"
        onClick={() => setAberto(true)}
        className={`h-8 px-2 gap-1 ${novoAtivo ? "text-emerald-700 hover:bg-emerald-50" : "text-red-600 hover:bg-red-50"}`}
        title={novoAtivo ? "Ativar local" : "Inativar local"}
      >
        {novoAtivo ? <Power className="w-4 h-4" /> : <PowerOff className="w-4 h-4" />}
        <span className="sr-only sm:not-sr-only">{novoAtivo ? "Ativar" : "Inativar"}</span>
      </Button>
      <AlertDialog open={aberto} onOpenChange={(v) => !mutacao.isPending && setAberto(v)}>
        <AlertDialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-md">
          <AlertDialogHeader>
            <AlertDialogTitle>{novoAtivo ? "Ativar" : "Inativar"} "{local.nome}"?</AlertDialogTitle>
            <AlertDialogDescription>
              {novoAtivo
                ? "O local volta a aparecer nas entradas, transferências e na OSR."
                : padrao
                  ? "Este local é padrão de entrada ou da OSR. Defina outro local como padrão antes de inativá-lo."
                  : "O local deixa de ser oferecido nas entradas, transferências e na OSR. O saldo e o histórico continuam guardados."}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={mutacao.isPending}>Voltar</AlertDialogCancel>
            <Button
              onClick={() => mutacao.mutate()}
              disabled={mutacao.isPending || (!novoAtivo && padrao)}
              className={`gap-2 text-white ${novoAtivo ? "bg-emerald-600 hover:bg-emerald-700" : "bg-red-600 hover:bg-red-700"}`}
            >
              {mutacao.isPending && <Loader2 className="w-4 h-4 animate-spin" />}
              {novoAtivo ? "Ativar" : "Inativar"}
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </>
  );
}
