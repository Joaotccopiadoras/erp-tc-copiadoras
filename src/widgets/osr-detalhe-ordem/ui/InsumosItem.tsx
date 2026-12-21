import { Wrench } from "lucide-react";
import { formatarMoeda } from "@/shared/lib/format";
import { formatarQuantidade, type OsrFichaInsumo, type OsrItem, type OsrItemInsumo } from "@/entities/osr";
import { EstornarConsumoButton, LancarConsumoForm } from "@/features/osr-consumo-insumo";

interface Props {
  item: OsrItem;
  consumos: OsrItemInsumo[];
  /** Insumos previstos na ficha técnica da carcaça (apenas sugestões). */
  sugestoes?: OsrFichaInsumo[];
  /** OSR aberta. */
  editavel: boolean;
}

/**
 * Peças/insumos efetivamente utilizados no item. Só o que o técnico lança aqui é
 * descontado da bancada e entra no custo real; a ficha técnica apenas sugere.
 */
export function InsumosItem({ item, consumos, sugestoes, editavel }: Props) {
  const emAndamento = editavel && item.status === "Em Andamento";
  if (!emAndamento && consumos.length === 0) return null;

  const total = consumos.reduce((s, c) => s + Number(c.custo_total ?? 0), 0);

  return (
    <div className="rounded-lg border border-slate-200 p-2 space-y-2">
      <p className="text-[11px] font-bold uppercase text-slate-600 flex items-center justify-between gap-2">
        <span className="flex items-center gap-1">
          <Wrench className="w-3 h-3" /> Peças e insumos utilizados ({consumos.length})
        </span>
        {consumos.length > 0 && <span className="text-slate-700 normal-case">{formatarMoeda(total)}</span>}
      </p>

      {consumos.length > 0 && (
        <ul className="divide-y divide-slate-100 text-xs">
          {consumos.map((c) => (
            <li key={c.id} className="py-1 flex flex-wrap items-center justify-between gap-x-3 gap-y-0.5">
              <span className="min-w-0 truncate">
                <strong>{c.produto?.nome ?? c.produto_nome ?? "Insumo"}</strong> · {formatarQuantidade(c.quantidade, c.unidade_medida)}
                {c.modo_lancamento === "SALDO_RESTANTE" && (
                  <span className="text-slate-400"> (pelo saldo restante)</span>
                )}
              </span>
              <span className="flex items-center gap-1">
                <span className="font-mono text-slate-700">{formatarMoeda(c.custo_total)}</span>
                {emAndamento && <EstornarConsumoButton consumo={c} />}
              </span>
            </li>
          ))}
        </ul>
      )}

      {emAndamento && (
        <LancarConsumoForm
          itemId={item.id}
          sugestoes={sugestoes}
          produtosLancados={consumos.map((c) => c.produto_id)}
        />
      )}
    </div>
  );
}
