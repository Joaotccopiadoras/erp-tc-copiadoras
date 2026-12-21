import { useMemo } from "react";
import { Link } from "react-router-dom";
import { Loader2, Plus, Recycle } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData } from "@/shared/lib/format";
import { OsrStatusBadge, buscarOrdensDaOst, formatarNumeroOsr, type OsrVinculoOst } from "@/entities/osr";

interface Props {
  ostId: string;
}

/**
 * Cartão "Recondicionamento" no detalhe da OST: OSRs ligadas (aberta pela OST, itens
 * recolhidos ou reinstalados nela), 15 por página, e o atalho "Abrir OSR" já preenchido.
 */
export function OsrVinculosOstCard({ ostId }: Props) {
  const fetcher = useMemo(() => buscarOrdensDaOst(ostId), [ostId]);
  const busca = usePaginatedSearch<OsrVinculoOst>({ queryKey: ["osr", "vinculos-ost", ostId], fetcher });

  return (
    <div className="bg-white border border-emerald-200 rounded-xl shadow-sm p-4 space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-bold text-slate-800 flex items-center gap-2">
          <Recycle className="w-4 h-4 text-emerald-600" /> Recondicionamento (OSR)
          {busca.carregando && <Loader2 className="w-3 h-3 animate-spin text-slate-400" />}
        </h3>
        <Button asChild size="sm" className="gap-1 bg-emerald-600 hover:bg-emerald-700 text-white">
          <Link to={`/recondicionamento?ost=${ostId}`}>
            <Plus className="w-4 h-4" /> Abrir OSR
          </Link>
        </Button>
      </div>

      {busca.erro ? (
        <p className="text-xs text-red-600">Não foi possível carregar as OSRs desta OST.</p>
      ) : busca.rows.length === 0 ? (
        <p className="text-xs text-slate-500">
          {busca.carregando ? "Carregando..." : "Nenhuma OSR ligada a esta OST. Use \"Abrir OSR\" para recondicionar o que foi recolhido."}
        </p>
      ) : (
        <ul className="divide-y divide-slate-100">
          {busca.rows.map((v) => (
            <li key={v.ordem_id} className="py-2 flex flex-wrap items-center gap-2 text-sm">
              <Link to={`/recondicionamento?osr=${v.ordem_id}`} className="font-mono font-bold text-indigo-600 hover:underline">
                {formatarNumeroOsr(v.numero_osr)}
              </Link>
              <OsrStatusBadge status={v.status} />
              <span className="text-xs text-slate-500">
                {formatarData(v.data_abertura)}
                {v.data_conclusao && ` → ${formatarData(v.data_conclusao)}`}
              </span>
              <span className="flex flex-wrap gap-1 text-[10px] font-bold uppercase">
                {v.aberta_pela_ost && <span className="px-1.5 py-0.5 rounded bg-sky-50 text-sky-700 border border-sky-200">Aberta pela OST</span>}
                {v.itens_recolhidos > 0 && (
                  <span className="px-1.5 py-0.5 rounded bg-amber-50 text-amber-800 border border-amber-200">
                    {v.itens_recolhidos} recolhido(s)
                  </span>
                )}
                {v.itens_reinstalados > 0 && (
                  <span className="px-1.5 py-0.5 rounded bg-emerald-50 text-emerald-700 border border-emerald-200">
                    {v.itens_reinstalados} reinstalado(s)
                  </span>
                )}
              </span>
            </li>
          ))}
        </ul>
      )}

      {busca.total > 0 && (
        <div className="flex items-center justify-between text-xs text-slate-500">
          <span>
            Página <strong className="text-slate-800">{busca.pagina + 1}</strong> de {busca.totalPaginas} · {busca.total} OSR(s)
          </span>
          {busca.totalPaginas > 1 && (
            <div className="flex gap-2">
              <Button variant="outline" size="sm" onClick={busca.paginaAnterior} disabled={busca.pagina === 0 || busca.carregando}>
                Anterior
              </Button>
              <Button
                variant="outline"
                size="sm"
                onClick={busca.proximaPagina}
                disabled={busca.pagina >= busca.totalPaginas - 1 || busca.carregando}
              >
                Próxima
              </Button>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
