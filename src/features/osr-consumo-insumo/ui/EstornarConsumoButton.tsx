import { useState } from "react";
import { Loader2, Undo2 } from "lucide-react";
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
import { formatarQuantidade, type OsrItemInsumo } from "@/entities/osr";
import { useConsumoInsumo } from "../model/useConsumoInsumo";

/** Estorno de um consumo lançado (o saldo volta ao lote). Para corrigir: estornar e lançar de novo. */
export function EstornarConsumoButton({ consumo }: { consumo: OsrItemInsumo }) {
  const { estornar } = useConsumoInsumo();
  const [aberto, setAberto] = useState(false);

  return (
    <>
      <Button
        size="sm"
        variant="ghost"
        onClick={() => setAberto(true)}
        className="h-6 px-2 text-[11px] gap-1 text-red-600 hover:bg-red-50"
        title="Estornar consumo"
      >
        <Undo2 className="w-3 h-3" /> Estornar
      </Button>
      <AlertDialog open={aberto} onOpenChange={(v) => !estornar.isPending && setAberto(v)}>
        <AlertDialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-md">
          <AlertDialogHeader>
            <AlertDialogTitle>Estornar consumo?</AlertDialogTitle>
            <AlertDialogDescription>
              {consumo.produto?.nome ?? consumo.produto_nome ?? "Insumo"} · {formatarQuantidade(consumo.quantidade, consumo.unidade_medida)}. O
              saldo volta ao lote da bancada e o custo sai do item.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={estornar.isPending}>Voltar</AlertDialogCancel>
            <Button
              onClick={() => estornar.mutate(consumo.id, { onSuccess: () => setAberto(false) })}
              disabled={estornar.isPending}
              className="gap-2 bg-red-600 hover:bg-red-700 text-white"
            >
              {estornar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Undo2 className="w-4 h-4" />}
              Estornar
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </>
  );
}
