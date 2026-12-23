import { useState } from "react";
import { Ban, CheckCheck, FileInput, Loader2, Send, Undo2 } from "lucide-react";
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
import {
  MIN_MOTIVO_PEDIDO,
  formatarNumeroPedido,
  pedidoRecebeNf,
  type AcaoPedidoCompra,
  type PedidoCompraDetalhe,
} from "@/entities/pedido-compra";
import { useAcaoPedidoCompra } from "../model/useAcaoPedidoCompra";

interface Props {
  pedido: Pick<PedidoCompraDetalhe, "id" | "numero_pedido" | "status" | "fornecedor_id" | "itens">;
  /** Rascunho com alterações não salvas: bloqueia o envio. */
  alteracoesPendentes?: boolean;
  /** Atalho para a Entrada de NF com o pedido pré-carregado. */
  onReceberNf?: (pedidoId: string) => void;
}

interface Config {
  titulo: string;
  descricao: string;
  botao: string;
  motivo: boolean;
  perigo: boolean;
}

/** Ações do fluxo da ordem de compra (fn_log_pedido_compra_acao), sempre com confirmação. */
export function AcoesPedidoCompra({ pedido, alteracoesPendentes = false, onReceberNf }: Props) {
  const [acao, setAcao] = useState<AcaoPedidoCompra | null>(null);
  const [motivo, setMotivo] = useState("");
  const executar = useAcaoPedidoCompra();
  const numero = formatarNumeroPedido(pedido.numero_pedido);
  const recebeu = pedido.itens.some((i) => i.quantidade_recebida > 0);

  const config: Record<AcaoPedidoCompra, Config> = {
    ENVIAR: {
      titulo: `Enviar ${numero} ao fornecedor?`,
      descricao: "A ordem sai do rascunho, fica bloqueada para edição e os itens passam a contar como “em compra”.",
      botao: "Enviar ordem",
      motivo: false,
      perigo: false,
    },
    VOLTAR_RASCUNHO: {
      titulo: `Voltar ${numero} para rascunho?`,
      descricao: "A ordem volta a ser editável e deixa de contar como “em compra” até ser enviada de novo.",
      botao: "Voltar para rascunho",
      motivo: false,
      perigo: false,
    },
    CANCELAR: {
      titulo: `Cancelar ${numero}?`,
      descricao: recebeu
        ? "O que já foi recebido continua no estoque; o saldo a receber deixa de contar como “em compra”. Esta ação não pode ser desfeita."
        : "A ordem deixa de contar como “em compra”. Esta ação não pode ser desfeita.",
      botao: "Cancelar ordem",
      motivo: pedido.status !== "RASCUNHO",
      perigo: true,
    },
    ENCERRAR: {
      titulo: `Encerrar ${numero} sem o restante?`,
      descricao: "Use quando o fornecedor não vai entregar o saldo. A ordem fica Concluída com o que chegou e o restante deixa de contar como “em compra”.",
      botao: "Encerrar ordem",
      motivo: true,
      perigo: false,
    },
  };

  const abrir = (a: AcaoPedidoCompra) => {
    setMotivo("");
    setAcao(a);
  };
  const atual = acao ? config[acao] : null;
  const motivoValido = !atual?.motivo || motivo.trim().length >= MIN_MOTIVO_PEDIDO;

  const confirmar = () => {
    if (!acao || !motivoValido) return;
    executar.mutate(
      { pedidoId: pedido.id, acao, motivo: atual?.motivo ? motivo : undefined },
      { onSuccess: () => setAcao(null) },
    );
  };

  const st = pedido.status;
  const semFornecedor = !pedido.fornecedor_id;
  const semItens = pedido.itens.length === 0;

  return (
    <div className="flex flex-wrap items-center gap-2">
      {pedidoRecebeNf(st) && onReceberNf && (
        <Button onClick={() => onReceberNf(pedido.id)} className="gap-2 bg-emerald-600 hover:bg-emerald-700 text-white">
          <FileInput className="w-4 h-4" /> Receber NF deste pedido
        </Button>
      )}
      {st === "RASCUNHO" && (
        <Button
          onClick={() => abrir("ENVIAR")}
          disabled={alteracoesPendentes || semFornecedor || semItens}
          title={
            alteracoesPendentes
              ? "Salve o rascunho antes de enviar"
              : semFornecedor
                ? "Escolha o fornecedor antes de enviar"
                : semItens
                  ? "Adicione itens antes de enviar"
                  : undefined
          }
          className="gap-2"
        >
          <Send className="w-4 h-4" /> Enviar
        </Button>
      )}
      {st === "ENVIADO" && !recebeu && (
        <Button variant="outline" onClick={() => abrir("VOLTAR_RASCUNHO")} className="gap-2 bg-white">
          <Undo2 className="w-4 h-4" /> Voltar para rascunho
        </Button>
      )}
      {st === "RECEBIDO_PARCIAL" && (
        <Button variant="outline" onClick={() => abrir("ENCERRAR")} className="gap-2 bg-white">
          <CheckCheck className="w-4 h-4" /> Encerrar sem o restante
        </Button>
      )}
      {(st === "RASCUNHO" || pedidoRecebeNf(st)) && (
        <Button variant="outline" onClick={() => abrir("CANCELAR")} className="gap-2 text-red-600 border-red-200 hover:bg-red-50 bg-white">
          <Ban className="w-4 h-4" /> Cancelar
        </Button>
      )}

      <AlertDialog open={!!acao} onOpenChange={(v) => !executar.isPending && !v && setAcao(null)}>
        <AlertDialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-lg">
          <AlertDialogHeader>
            <AlertDialogTitle>{atual?.titulo}</AlertDialogTitle>
            <AlertDialogDescription>{atual?.descricao}</AlertDialogDescription>
          </AlertDialogHeader>
          {atual?.motivo && (
            <div className="space-y-1">
              <label className="text-[11px] font-bold uppercase text-red-700">Motivo *</label>
              <Textarea
                value={motivo}
                onChange={(e) => setMotivo(e.target.value)}
                placeholder={acao === "ENCERRAR" ? "Ex.: fornecedor sem estoque do restante" : "Ex.: preço reajustado, comprado de outro fornecedor..."}
                className="bg-white min-h-[80px] text-sm"
                autoFocus
              />
              {!motivoValido && motivo.length > 0 && (
                <p className="text-[11px] text-red-600">Mínimo de {MIN_MOTIVO_PEDIDO} caracteres.</p>
              )}
            </div>
          )}
          <AlertDialogFooter>
            <AlertDialogCancel disabled={executar.isPending}>Voltar</AlertDialogCancel>
            <Button
              onClick={confirmar}
              disabled={executar.isPending || !motivoValido}
              className={`gap-2 ${atual?.perigo ? "bg-red-600 hover:bg-red-700 text-white" : ""}`}
            >
              {executar.isPending && <Loader2 className="w-4 h-4 animate-spin" />}
              {atual?.botao}
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
