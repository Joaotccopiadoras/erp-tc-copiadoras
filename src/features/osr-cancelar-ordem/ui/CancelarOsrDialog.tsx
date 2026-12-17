import { useState, type ReactNode } from "react";
import { Ban, Loader2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Textarea } from "@/shared/components/ui/textarea";
import {
  AlertDialog,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/shared/components/ui/alert-dialog";
import { MIN_MOTIVO_CANCELAMENTO, formatarNumeroOsr, ordemAberta, type OsrOrdem } from "@/entities/osr";
import { useCancelarOsr } from "../model/useCancelarOsr";

interface Props {
  ordem: Pick<OsrOrdem, "id" | "numero_osr" | "status" | "requisicao_id">;
  /** Renderização do gatilho (botão do cabeçalho ou item de menu). */
  gatilho?: (abrir: () => void) => ReactNode;
}

/** Cancela OSR Pendente / Em Andamento com motivo obrigatório. */
export function CancelarOsrDialog({ ordem, gatilho }: Props) {
  const [aberto, setAberto] = useState(false);
  const [motivo, setMotivo] = useState("");
  const cancelar = useCancelarOsr();

  if (!ordemAberta(ordem.status)) return null;

  const abrir = () => {
    setMotivo("");
    setAberto(true);
  };
  const motivoValido = motivo.trim().length >= MIN_MOTIVO_CANCELAMENTO;

  return (
    <>
      {gatilho ? (
        gatilho(abrir)
      ) : (
        <Button variant="outline" onClick={abrir} className="gap-2 text-red-600 border-red-200 hover:bg-red-50">
          <Ban className="w-4 h-4" /> Cancelar OSR
        </Button>
      )}
      <AlertDialog open={aberto} onOpenChange={(v) => !cancelar.isPending && setAberto(v)}>
        <AlertDialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-lg">
          <AlertDialogHeader>
            <AlertDialogTitle>Cancelar {formatarNumeroOsr(ordem.numero_osr)}?</AlertDialogTitle>
            <AlertDialogDescription>
              Cronômetros em andamento são encerrados e os ativos ainda não finalizados voltam a ficar disponíveis.
              {ordem.requisicao_id && " A requisição de origem volta para Pendente, com o motivo registrado."} Esta ação
              não pode ser desfeita.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <div className="space-y-1">
            <label className="text-[11px] font-bold uppercase text-red-700">Motivo do cancelamento *</label>
            <Textarea
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
              placeholder="Ex.: cliente desistiu do serviço, item enviado por engano..."
              className="bg-white min-h-[80px] text-sm"
              autoFocus
            />
            {!motivoValido && motivo.length > 0 && (
              <p className="text-[11px] text-red-600">Mínimo de {MIN_MOTIVO_CANCELAMENTO} caracteres.</p>
            )}
          </div>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={cancelar.isPending}>Voltar</AlertDialogCancel>
            <Button
              onClick={() => cancelar.mutate({ ordemId: ordem.id, motivo }, { onSuccess: () => setAberto(false) })}
              disabled={cancelar.isPending || !motivoValido}
              className="bg-red-600 hover:bg-red-700 text-white gap-2"
            >
              {cancelar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Ban className="w-4 h-4" />}
              Cancelar OSR
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </>
  );
}
