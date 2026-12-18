import { Button } from "@/shared/components/ui/button";
import type { PaginatedSearchState } from "@/shared/hooks/usePaginatedSearch";

/** Rodapé de paginação no servidor (15 por página). */
export function RodapePaginas<T>({ busca }: { busca: PaginatedSearchState<T> }) {
  return (
    <div className="p-3 border-t flex flex-wrap items-center justify-between gap-2 bg-slate-50 text-xs text-slate-500">
      <span>
        Página <strong className="text-slate-800">{busca.pagina + 1}</strong> de {busca.totalPaginas} · {busca.total}{" "}
        registro(s)
      </span>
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
    </div>
  );
}
