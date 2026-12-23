import { Factory, Star, Truck, Wrench } from "lucide-react";
import { formatarQtd, type ProdutoCatalogo } from "../model/catalogo";

/** Saldo total (vermelho quando negativo) com a quebra por local. */
export function SaldosCatalogo({
  produto,
  compacto = false,
}: {
  produto: Pick<ProdutoCatalogo, "saldo_disponivel_total" | "saldos_por_local" | "unidade_medida">;
  compacto?: boolean;
}) {
  const total = produto.saldo_disponivel_total;
  return (
    <div className="flex flex-wrap items-center gap-1.5">
      <span
        className={`text-xs font-bold px-2 py-0.5 rounded-md border ${
          total < 0
            ? "bg-red-50 text-red-700 border-red-200"
            : total === 0
              ? "bg-slate-50 text-slate-500 border-slate-200"
              : "bg-emerald-50 text-emerald-700 border-emerald-200"
        }`}
        title={total < 0 ? "Saldo negativo: aguardando a NF de entrada" : "Saldo disponível total"}
      >
        {formatarQtd(total)} {produto.unidade_medida}
      </span>
      {!compacto &&
        produto.saldos_por_local.map((s) => (
          <span
            key={s.local_id}
            className={`text-[10px] px-1.5 py-0.5 rounded border ${
              s.quantidade_disponivel < 0
                ? "bg-red-50 text-red-700 border-red-200 font-bold"
                : "bg-white text-slate-600 border-slate-200"
            }`}
            title={s.ativo ? undefined : "Local inativo"}
          >
            {s.local_nome}: {formatarQtd(s.quantidade_disponivel)}
            {s.quantidade_reservada > 0 && ` (res. ${formatarQtd(s.quantidade_reservada)})`}
          </span>
        ))}
    </div>
  );
}

/** Em recondicionamento, em compra e média das avaliações (só o que houver). */
export function IndicadoresCatalogo({
  produto,
}: {
  produto: Pick<ProdutoCatalogo, "qtd_em_recondicionamento" | "qtd_em_compra" | "nota_media" | "qtd_avaliacoes">;
}) {
  return (
    <div className="flex flex-wrap items-center gap-1.5 text-[10px]">
      {produto.qtd_em_recondicionamento > 0 && (
        <span className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded bg-amber-50 text-amber-800 border border-amber-200">
          <Wrench className="w-3 h-3" /> {formatarQtd(produto.qtd_em_recondicionamento)} em recondicionamento
        </span>
      )}
      {produto.qtd_em_compra > 0 && (
        <span className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded bg-sky-50 text-sky-800 border border-sky-200">
          <Truck className="w-3 h-3" /> {formatarQtd(produto.qtd_em_compra)} em compra
        </span>
      )}
      {produto.nota_media !== null && produto.qtd_avaliacoes > 0 && (
        <span className="inline-flex items-center gap-1 px-1.5 py-0.5 rounded bg-yellow-50 text-yellow-800 border border-yellow-200">
          <Star className="w-3 h-3 fill-yellow-400 text-yellow-500" />
          {produto.nota_media.toLocaleString("pt-BR", { minimumFractionDigits: 1, maximumFractionDigits: 1 })} (
          {produto.qtd_avaliacoes})
        </span>
      )}
    </div>
  );
}

/** Marca/fabricante da peça (separada dos modelos compatíveis). */
export function FabricanteTag({ nome }: { nome: string | null }) {
  if (!nome) return null;
  return (
    <span className="inline-flex items-center gap-1 text-[11px] text-slate-600">
      <Factory className="w-3 h-3 text-slate-400" /> {nome}
    </span>
  );
}
