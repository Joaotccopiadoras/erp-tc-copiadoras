import { useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { CheckCircle2, ClipboardCheck, Loader2, MapPin } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { Input } from "@/shared/components/ui/input";
import { toast } from "@/shared/hooks/use-toast";
import { parseDecimalBR } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { listarSaldosProduto } from "@/entities/estoque";
import { listarLocaisAtivos } from "@/entities/local-estoque";
import { formatarQtd } from "@/entities/produto";
import type { MovimentoEstoque } from "../api/movimentarEstoque";
import type { ProdutoMovimentavel } from "../model/types";
import { useMovimentarEstoqueLote } from "../model/useMovimentacaoEstoque";

interface Props {
  produto: ProdutoMovimentavel | null;
  onFechar: () => void;
}

/** Valor editável sem separador de milhar (o "." seria lido como decimal). */
const paraCampo = (v: number) => String(v).replace(".", ",");

interface LinhaContagem {
  local_id: string;
  nome: string;
  atual: number;
}

/**
 * Balanço físico por local: cada diferença entre o contado e o saldo vira um
 * ajuste (+/−) de origem INVENTARIO, todos numa transação no servidor.
 * Locais inativos aparecem só se ainda tiverem saldo (para zerar).
 */
export function InventarioDialog({ produto, onFechar }: Props) {
  const aberto = produto !== null;
  const [contado, setContado] = useState<Record<string, string>>({});
  const lote = useMovimentarEstoqueLote();
  const unidade = produto?.unidade_medida || "un";

  const saldos = useQuery({
    queryKey: ["estoque", "saldos", produto?.id],
    queryFn: () => listarSaldosProduto(produto!.id),
    enabled: aberto,
  });
  const locais = useQuery({ queryKey: ["estoque", "locais-ativos"], queryFn: listarLocaisAtivos, enabled: aberto });

  const linhas = useMemo<LinhaContagem[]>(() => {
    const s = saldos.data ?? [];
    const ativos = (locais.data ?? []).map((l) => ({
      local_id: l.id,
      nome: l.nome,
      atual: s.find((x) => x.local_id === l.id)?.quantidade_disponivel ?? 0,
    }));
    const inativosComSaldo = s
      .filter((x) => !x.ativo && x.quantidade_disponivel !== 0)
      .map((x) => ({ local_id: x.local_id, nome: `${x.local_nome} (inativo)`, atual: x.quantidade_disponivel }));
    return [...ativos, ...inativosComSaldo];
  }, [saldos.data, locais.data]);

  // Sem digitação, o contado é o próprio saldo (inclusive negativo: não gera ajuste).
  const valor = (l: LinhaContagem) => (contado[l.local_id] === undefined ? l.atual : parseDecimalBR(contado[l.local_id]));
  const invalido = linhas.some((l) => {
    if (contado[l.local_id] === undefined) return false;
    const v = valor(l);
    return !Number.isFinite(v) || v < 0 || (unidade === "un" && !Number.isInteger(v));
  });
  const totalContado = linhas.reduce((acc, l) => acc + valor(l), 0);
  const totalAtual = linhas.reduce((acc, l) => acc + l.atual, 0);

  const fechar = () => {
    setContado({});
    onFechar();
  };

  const salvar = () => {
    if (!produto || invalido) return;
    const documento = `INV-${new Date().toISOString().slice(0, 10).replace(/-/g, "")}-${Date.now().toString().slice(-5)}`;
    const movimentos: MovimentoEstoque[] = linhas
      .filter((l) => valor(l) !== l.atual)
      .map((l) => {
        const diferenca = Math.round((valor(l) - l.atual) * 1000) / 1000;
        return {
          produto_id: produto.id,
          tipo: diferenca > 0 ? "AJUSTE_POSITIVO" : "AJUSTE_NEGATIVO",
          quantidade: Math.abs(diferenca),
          local_origem_id: diferenca > 0 ? null : l.local_id,
          local_destino_id: diferenca > 0 ? l.local_id : null,
          origem_modulo: "INVENTARIO",
          documento_ref: documento,
          fornecedor_cliente: "Balanço físico",
          centro_custo: "Ajuste de inventário",
          observacao: `Contagem: ${formatarQtd(l.atual)} → ${formatarQtd(valor(l))} em ${l.nome}`,
          // Local negativo (venda antes da NF) contado como 0 sobe com ajuste positivo;
          // o contado nunca é negativo, então o ajuste negativo não passa do saldo atual.
        };
      });
    if (movimentos.length === 0) {
      toast({ title: "Nada a ajustar", description: "A contagem é igual ao saldo de todos os locais." });
      return;
    }
    lote.mutate(movimentos, {
      onSuccess: () => {
        toast({ title: "Inventário concluído", description: `${movimentos.length} ajuste(s) lançado(s) (${documento}).` });
        fechar();
      },
      onError: (e) => toast({ title: "Erro ao lançar o inventário", description: mensagemErro(e), variant: "destructive" }),
    });
  };

  return (
    <Dialog open={aberto} onOpenChange={(o) => !o && fechar()}>
      <DialogContent className="max-w-2xl grid-cols-[minmax(0,1fr)] w-[calc(100vw-2rem)] max-h-[90vh] overflow-y-auto overflow-x-hidden">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <ClipboardCheck className="w-5 h-5 text-emerald-600" /> Inventário por local
          </DialogTitle>
          <DialogDescription className="truncate pr-6">
            {produto?.sku ? `${produto.sku} · ` : ""}
            {produto?.nome}
          </DialogDescription>
        </DialogHeader>

        <div className="flex flex-col sm:flex-row gap-2 sm:justify-between sm:items-center bg-slate-50 p-3 rounded-lg border border-slate-200 min-w-0">
          <p className="text-xs text-slate-500 max-w-sm">
            Cada diferença vira um ajuste (+ ou −) no extrato do local; nada é sobrescrito.
          </p>
          <div className="sm:text-right shrink-0">
            <p className="text-2xl font-black text-slate-800">
              {formatarQtd(totalContado)} <span className="text-sm font-medium text-slate-500">{unidade}</span>
            </p>
            <p className={`text-[11px] ${totalAtual < 0 ? "text-red-600 font-bold" : "text-slate-400"}`}>
              Atual: {formatarQtd(totalAtual)} {unidade}
            </p>
          </div>
        </div>

        <div className="space-y-2 max-h-[45vh] overflow-y-auto pr-1 min-w-0">
          {saldos.isLoading || locais.isLoading ? (
            <p className="text-sm text-slate-500 flex items-center gap-2">
              <Loader2 className="w-4 h-4 animate-spin" /> Carregando saldos...
            </p>
          ) : (
            linhas.map((l) => (
              <div key={l.local_id} className="flex justify-between items-center gap-3 p-3 bg-white border border-slate-200 rounded-lg">
                <div className="flex items-center gap-3 min-w-0">
                  <MapPin className="w-4 h-4 text-slate-400 shrink-0" />
                  <div className="min-w-0">
                    <p className="font-semibold text-slate-800 text-sm truncate">{l.nome}</p>
                    <p className={`text-[11px] ${l.atual < 0 ? "text-red-600 font-bold" : "text-slate-500"}`}>
                      Saldo atual: {formatarQtd(l.atual)}
                    </p>
                  </div>
                </div>
                <div className="flex items-center gap-2 shrink-0">
                  <span className="text-xs font-bold text-slate-400 uppercase">Físico</span>
                  <Input
                    inputMode="decimal"
                    aria-label={`Contagem em ${l.nome}`}
                    value={contado[l.local_id] ?? paraCampo(l.atual)}
                    onChange={(e) => setContado((prev) => ({ ...prev, [l.local_id]: e.target.value }))}
                    className="w-24 text-center font-bold text-emerald-700 bg-emerald-50 border-emerald-200"
                  />
                </div>
              </div>
            ))
          )}
        </div>
        {invalido && (
          <p className="text-xs text-red-700">
            Informe quantidades maiores ou iguais a zero{unidade === "un" ? ", em unidades inteiras" : ""}.
          </p>
        )}

        <DialogFooter>
          <Button variant="outline" onClick={fechar} disabled={lote.isPending}>
            Cancelar
          </Button>
          <Button onClick={salvar} disabled={lote.isPending || saldos.isLoading || invalido} className="bg-emerald-600 hover:bg-emerald-700">
            {lote.isPending ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : <CheckCircle2 className="w-4 h-4 mr-2" />}
            Confirmar balanço
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
