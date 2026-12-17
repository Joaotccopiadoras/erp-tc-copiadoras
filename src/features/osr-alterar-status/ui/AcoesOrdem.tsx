import { CheckCircle2, PlayCircle } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { itemFinalizado, type OsrOrdemDetalhe } from "@/entities/osr";
import { useAlterarStatusOsr } from "../model/useAlterarStatusOsr";

export function AcoesOrdem({ ordem }: { ordem: OsrOrdemDetalhe }) {
  const { iniciarOrdem, concluirOrdem } = useAlterarStatusOsr();
  const pendentes = ordem.itens.filter((i) => !itemFinalizado(i.status)).length;

  if (ordem.status === "Pendente") {
    return (
      <Button
        onClick={() => iniciarOrdem.mutate(ordem)}
        disabled={iniciarOrdem.isPending}
        className="bg-blue-600 hover:bg-blue-700 text-white gap-2"
      >
        <PlayCircle className="w-4 h-4" /> Iniciar OSR
      </Button>
    );
  }

  if (ordem.status === "Em Andamento") {
    return (
      <Button
        onClick={() => concluirOrdem.mutate(ordem)}
        disabled={concluirOrdem.isPending || pendentes > 0}
        title={pendentes > 0 ? `Finalize ou descarte os ${pendentes} item(ns) restantes` : undefined}
        className="bg-emerald-600 hover:bg-emerald-700 text-white gap-2"
      >
        <CheckCircle2 className="w-4 h-4" /> Concluir OSR
      </Button>
    );
  }

  return null;
}
