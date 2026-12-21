import { useState } from "react";
import { CheckCircle2, Loader2, ShoppingCart, XCircle } from "lucide-react";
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
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  MIN_MOTIVO_NEGACAO,
  STATUS_REQ_COMPRAS,
  STATUS_REQ_NEGADO,
  STATUS_REQ_PENDENTE,
  type Requisicao,
} from "@/entities/requisicao";
import { useDecisaoRequisicao } from "../model/useDecisaoRequisicao";

type Acao = "atender" | "compras" | "negar" | null;

const qtd = (v: number | null | undefined) => Number(v ?? 0).toLocaleString("pt-BR", { maximumFractionDigits: 3 });

/** Decisões do estoquista sobre uma requisição: entregar e baixar, enviar p/ compras ou negar. */
export function AcoesRequisicao({ requisicao: r }: { requisicao: Requisicao }) {
  const [acao, setAcao] = useState<Acao>(null);
  const [texto, setTexto] = useState("");
  const { atender, alterarStatus } = useDecisaoRequisicao();
  const pendente = r.status === STATUS_REQ_PENDENTE;
  const podeAtender = pendente || r.status === STATUS_REQ_COMPRAS;
  if (!podeAtender) return null;

  const saldo = r.produto?.estoque_atual ?? null;
  // Fração só para insumos medidos em g, kg, ml, l...; "un" é inteiro (mesma regra de fn_req_atender)
  const fracionada = (r.produto?.unidade_medida ?? "un") === "un" && !Number.isInteger(Number(r.quantidade));
  const bloqueioAtender = !r.produto_id
    ? "Item não cadastrado no catálogo: sem baixa automática. Cadastre o produto ou envie para compras."
    : fracionada
      ? "Quantidade fracionada: este produto é controlado em unidades inteiras."
      : saldo != null && saldo < Number(r.quantidade)
        ? `Estoque insuficiente: saldo ${qtd(saldo)}, pedido ${qtd(r.quantidade)}.`
        : null;
  const ocupado = atender.isPending || alterarStatus.isPending;

  const abrir = (a: Acao) => {
    setTexto("");
    setAcao(a);
  };
  const fechar = () => {
    if (!ocupado) setAcao(null);
  };

  const confirmar = () => {
    if (acao === "atender") {
      atender.mutate(r.id, {
        onSuccess: (res) => {
          toast({
            title: "Material entregue",
            description: `${res.produto}: saldo ${qtd(res.saldo_anterior)} → ${qtd(res.saldo_atual)} (saída registrada).`,
          });
          setAcao(null);
        },
        onError: (e) => toast({ title: "Não foi possível atender", description: mensagemErro(e), variant: "destructive" }),
      });
      return;
    }
    const status = acao === "negar" ? STATUS_REQ_NEGADO : STATUS_REQ_COMPRAS;
    alterarStatus.mutate(
      { reqId: r.id, status, motivo: texto.trim() || null },
      {
        onSuccess: () => {
          toast({ title: acao === "negar" ? "Requisição negada" : "Enviada para compras" });
          setAcao(null);
        },
        onError: (e) => toast({ title: "Não foi possível alterar", description: mensagemErro(e), variant: "destructive" }),
      },
    );
  };

  const motivoCurto = acao === "negar" && texto.trim().length < MIN_MOTIVO_NEGACAO;

  return (
    <div className="flex flex-col gap-1.5">
      <Button
        size="sm"
        onClick={() => abrir("atender")}
        className="h-7 text-[11px] bg-emerald-600 hover:bg-emerald-700 text-white w-full"
      >
        <CheckCircle2 className="w-3 h-3 mr-1" /> Entregar e baixar
      </Button>
      {pendente && (
        <>
          <Button
            size="sm"
            onClick={() => abrir("compras")}
            className="h-7 text-[11px] bg-indigo-600 hover:bg-indigo-700 text-white w-full"
          >
            <ShoppingCart className="w-3 h-3 mr-1" /> Falta: comprar
          </Button>
          <Button
            size="sm"
            variant="outline"
            onClick={() => abrir("negar")}
            className="h-7 text-[11px] text-red-600 hover:bg-red-50 border-red-200 w-full"
          >
            <XCircle className="w-3 h-3 mr-1" /> Negar pedido
          </Button>
        </>
      )}

      <AlertDialog open={acao !== null} onOpenChange={(o) => !o && fechar()}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>
              {acao === "atender" ? "Entregar e baixar do estoque?" : acao === "compras" ? "Enviar para compras?" : "Negar requisição?"}
            </AlertDialogTitle>
            <AlertDialogDescription asChild>
              <div className="space-y-2 text-sm text-slate-600">
                <p>
                  <strong className="text-slate-800">{r.produto_texto ?? r.produto?.nome ?? "Item"}</strong> × {qtd(r.quantidade)}
                  {r.documento_ref && (
                    <>
                      {" "}
                      · Referência <span className="font-mono font-semibold text-violet-700">{r.documento_ref}</span>
                    </>
                  )}
                </p>
                {acao === "atender" &&
                  (bloqueioAtender ? (
                    <p className="text-red-700 bg-red-50 border border-red-200 rounded-md p-2">{bloqueioAtender}</p>
                  ) : (
                    <p>
                      O estoque será reduzido em {qtd(r.quantidade)}
                      {saldo != null && ` (saldo atual ${qtd(saldo)} → ${qtd(saldo - Number(r.quantidade))})`} e a saída
                      fica registrada nas movimentações.
                    </p>
                  ))}
                {acao === "compras" && <p>O item ficará pendente de compra para a equipe de suprimentos.</p>}
              </div>
            </AlertDialogDescription>
          </AlertDialogHeader>

          {(acao === "compras" || acao === "negar") && (
            <div className="space-y-1">
              <label className="text-xs font-bold text-slate-500 uppercase">
                {acao === "negar" ? "Motivo da negação *" : "Observação (opcional)"}
              </label>
              <Textarea
                value={texto}
                onChange={(e) => setTexto(e.target.value)}
                maxLength={500}
                rows={3}
                placeholder={acao === "negar" ? `Mínimo de ${MIN_MOTIVO_NEGACAO} caracteres` : "Ex.: fornecedor, prazo..."}
                className="bg-white"
              />
            </div>
          )}

          <AlertDialogFooter>
            <AlertDialogCancel disabled={ocupado}>Voltar</AlertDialogCancel>
            <Button
              onClick={confirmar}
              disabled={ocupado || motivoCurto || (acao === "atender" && !!bloqueioAtender)}
              className={
                acao === "negar"
                  ? "bg-red-600 hover:bg-red-700 text-white"
                  : acao === "compras"
                    ? "bg-indigo-600 hover:bg-indigo-700 text-white"
                    : "bg-emerald-600 hover:bg-emerald-700 text-white"
              }
            >
              {ocupado && <Loader2 className="w-4 h-4 mr-1 animate-spin" />}
              {acao === "atender" ? "Confirmar entrega" : acao === "compras" ? "Enviar para compras" : "Negar"}
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
