import { useState } from "react";
import { AlertTriangle, Check, FlaskConical, Lightbulb, Loader2, Plus, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { formatarMoeda, parseDecimalBR } from "@/shared/lib/format";
import {
  LoteSearchModal,
  formatarQuantidade,
  type ModoLancamentoInsumo,
  type OsrBancadaLote,
  type OsrFichaInsumo,
} from "@/entities/osr";
import { useConsumoInsumo } from "../model/useConsumoInsumo";

interface Props {
  itemId: string;
  /** Insumos previstos na ficha técnica: apenas sugestões, nada é lançado sozinho. */
  sugestoes?: OsrFichaInsumo[];
  /** Produtos já lançados no item (marca a sugestão como usada). */
  produtosLancados?: string[];
}

interface Alvo {
  produtoId: string | null;
  produtoNome: string | null;
  /** Quantidade prevista na ficha (pré-preenche o lançamento). */
  quantidadePrevista: number | null;
  unidadePrevista: string | null;
}

const fmtInput = (n: number) => String(n).replace(".", ",");

/**
 * Lançamento de consumo de insumos da bancada no item.
 * Sugestões da ficha → abre os lotes daquele insumo com a quantidade prevista pré-preenchida;
 * "Outro insumo" → qualquer lote aberto. O técnico confirma cada lançamento.
 */
export function LancarConsumoForm({ itemId, sugestoes = [], produtosLancados = [] }: Props) {
  const { lancar } = useConsumoInsumo();
  const [alvo, setAlvo] = useState<Alvo | null>(null);
  const [modalAberto, setModalAberto] = useState(false);
  const [lote, setLote] = useState<OsrBancadaLote | null>(null);
  const [modo, setModo] = useState<ModoLancamentoInsumo>("QUANTIDADE");
  const [valor, setValor] = useState("");

  const abrirLotes = (a: Alvo) => {
    setAlvo(a);
    setModalAberto(true);
  };

  const escolherLote = (l: OsrBancadaLote) => {
    setLote(l);
    setModo("QUANTIDADE");
    setValor(alvo?.quantidadePrevista ? fmtInput(alvo.quantidadePrevista) : "");
  };

  const cancelar = () => {
    setLote(null);
    setAlvo(null);
    setValor("");
  };

  const numero = parseDecimalBR(valor);
  const saldo = Number(lote?.saldo ?? 0);
  const usado = modo === "QUANTIDADE" ? numero : saldo - numero;
  const restante = modo === "QUANTIDADE" ? saldo - numero : numero;
  const valido = valor.trim() !== "" && usado > 0 && restante >= 0 && usado <= saldo;
  const unidadeDiferente =
    !!lote && !!alvo?.unidadePrevista && alvo.produtoId === lote.produto_id && alvo.unidadePrevista !== lote.unidade_medida;

  const confirmar = () => {
    if (!lote || !valido) return;
    lancar.mutate(
      {
        itemId,
        loteId: lote.id,
        valor: modo === "QUANTIDADE" ? { quantidadeUsada: numero } : { saldoRestante: numero },
      },
      { onSuccess: cancelar },
    );
  };

  return (
    <div className="space-y-2">
      {!lote && (
        <div className="flex flex-wrap items-center gap-1.5">
          {sugestoes.length > 0 && (
            <span className="text-[10px] font-bold uppercase text-amber-700 flex items-center gap-1">
              <Lightbulb className="w-3 h-3" /> Ficha sugere:
            </span>
          )}
          {sugestoes.map((s) => {
            const usado = produtosLancados.includes(s.produto_id);
            return (
              <button
                key={s.id}
                type="button"
                onClick={() =>
                  abrirLotes({
                    produtoId: s.produto_id,
                    produtoNome: s.produto?.nome ?? null,
                    quantidadePrevista: Number(s.quantidade_prevista),
                    unidadePrevista: s.unidade_medida,
                  })
                }
                className={`text-[11px] px-2 py-1 rounded-full border flex items-center gap-1 max-w-full ${
                  usado
                    ? "bg-emerald-50 border-emerald-200 text-emerald-700"
                    : "bg-amber-50 border-amber-200 text-amber-800 hover:bg-amber-100"
                }`}
                title="Usar este insumo: escolha o lote da bancada"
              >
                {usado ? <Check className="w-3 h-3 shrink-0" /> : <Plus className="w-3 h-3 shrink-0" />}
                <span className="truncate">
                  {s.produto?.nome ?? "Insumo"} · {formatarQuantidade(s.quantidade_prevista, s.unidade_medida)}
                </span>
              </button>
            );
          })}
          <button
            type="button"
            onClick={() => abrirLotes({ produtoId: null, produtoNome: null, quantidadePrevista: null, unidadePrevista: null })}
            className="text-[11px] px-2 py-1 rounded-full border border-dashed border-slate-300 text-slate-600 hover:bg-slate-50 flex items-center gap-1"
          >
            <FlaskConical className="w-3 h-3" /> {sugestoes.length > 0 ? "Outro insumo" : "Lançar insumo da bancada"}
          </button>
        </div>
      )}

      {lote && (
        <div className="border border-emerald-200 bg-emerald-50/50 rounded-lg p-2 space-y-2">
          <div className="flex items-start justify-between gap-2">
            <div className="min-w-0 text-xs">
              <p className="font-bold text-slate-800 truncate">{lote.produto_nome}</p>
              <p className="text-slate-500">
                Saldo do lote {formatarQuantidade(lote.saldo, lote.unidade_medida)} ·{" "}
                {formatarMoeda(lote.custo_unitario)}/{lote.unidade_medida}
                {lote.documento_ref && ` · ${lote.documento_ref}`}
              </p>
            </div>
            <Button variant="ghost" size="icon" onClick={cancelar} disabled={lancar.isPending} className="h-6 w-6 shrink-0">
              <X className="w-3.5 h-3.5" />
            </Button>
          </div>

          <div className="flex flex-col sm:flex-row sm:items-center gap-2">
            <div className="flex bg-white border rounded-md p-0.5 text-[11px] font-bold shrink-0">
              {(["QUANTIDADE", "SALDO_RESTANTE"] as const).map((m) => (
                <button
                  key={m}
                  type="button"
                  onClick={() => {
                    setModo(m);
                    setValor("");
                  }}
                  className={`px-2 py-1 rounded ${modo === m ? "bg-emerald-600 text-white" : "text-slate-500"}`}
                >
                  {m === "QUANTIDADE" ? "Quantidade usada" : "Saldo restante"}
                </button>
              ))}
            </div>
            <div className="flex items-center gap-1">
              <Input
                inputMode="decimal"
                value={valor}
                onChange={(e) => setValor(e.target.value)}
                onKeyDown={(e) => e.key === "Enter" && confirmar()}
                placeholder={modo === "QUANTIDADE" ? "Ex.: 120" : "Quanto sobrou"}
                className="bg-white h-8 w-28 text-right"
                autoFocus
              />
              <span className="text-xs text-slate-600">{lote.unidade_medida}</span>
            </div>
          </div>

          {unidadeDiferente && (
            <p className="text-[11px] text-amber-700 flex items-start gap-1">
              <AlertTriangle className="w-3 h-3 mt-0.5 shrink-0" />
              A ficha prevê em {alvo?.unidadePrevista}, mas o lote está em {lote.unidade_medida}: confira a quantidade.
            </p>
          )}

          <div className="flex flex-wrap items-center justify-between gap-2">
            <p className={`text-[11px] ${valor.trim() && !valido ? "text-red-600" : "text-slate-600"}`}>
              {valor.trim() === ""
                ? "Informe a quantidade."
                : valido
                  ? `Consumo ${formatarQuantidade(usado, lote.unidade_medida)} · custo ${formatarMoeda(
                      usado * Number(lote.custo_unitario),
                    )} · saldo depois ${formatarQuantidade(restante, lote.unidade_medida)}`
                  : `Valor inválido: o consumo deve ser maior que zero e até ${formatarQuantidade(saldo, lote.unidade_medida)}.`}
            </p>
            <div className="flex gap-2">
              <Button size="sm" variant="outline" onClick={cancelar} disabled={lancar.isPending} className="h-7 text-[11px]">
                Cancelar
              </Button>
              <Button
                size="sm"
                onClick={confirmar}
                disabled={!valido || lancar.isPending}
                className="h-7 text-[11px] gap-1 bg-emerald-600 hover:bg-emerald-700 text-white"
              >
                {lancar.isPending ? <Loader2 className="w-3 h-3 animate-spin" /> : <Check className="w-3 h-3" />}
                Lançar consumo
              </Button>
            </div>
          </div>
        </div>
      )}

      <LoteSearchModal
        isOpen={modalAberto}
        onClose={() => setModalAberto(false)}
        onSelect={escolherLote}
        produtoId={alvo?.produtoId}
        produtoNome={alvo?.produtoNome}
      />
    </div>
  );
}
