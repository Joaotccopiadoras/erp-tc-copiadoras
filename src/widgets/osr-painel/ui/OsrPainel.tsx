import { useEffect, useMemo, useState } from "react";
import { keepPreviousData, useQuery } from "@tanstack/react-query";
import { Loader2, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { PAGE_SIZE } from "@/shared/hooks/usePaginatedSearch";
import { OSR_STATUS_PAINEL, OsrCard, OsrStatusBadge, buscarOrdensPorStatus, type OsrStatus } from "@/entities/osr";

const COR_COLUNA: Record<string, string> = {
  Pendente: "border-t-slate-400",
  "Em Andamento": "border-t-blue-500",
  Concluída: "border-t-emerald-500",
};

function ColunaStatus({ status, termo, onAbrir }: { status: OsrStatus; termo: string; onAbrir: (id: string) => void }) {
  const [pagina, setPagina] = useState(0);
  const fetcher = useMemo(() => buscarOrdensPorStatus(status), [status]);

  const { data, isFetching, error } = useQuery({
    queryKey: ["osr", "painel", status, termo, pagina],
    queryFn: () => fetcher({ termo, from: pagina * PAGE_SIZE, to: pagina * PAGE_SIZE + PAGE_SIZE - 1 }),
    placeholderData: keepPreviousData,
  });

  const total = data?.total ?? 0;
  const totalPaginas = Math.max(1, Math.ceil(total / PAGE_SIZE));

  return (
    <div className={`bg-slate-50 rounded-xl border border-t-4 ${COR_COLUNA[status] ?? ""} flex flex-col min-h-[420px]`}>
      <div className="p-3 border-b flex items-center justify-between">
        <OsrStatusBadge status={status} />
        <span className="text-xs font-bold text-slate-500 flex items-center gap-1">
          {isFetching && <Loader2 className="w-3 h-3 animate-spin" />}
          {total}
        </span>
      </div>
      <div className="p-3 space-y-2 flex-1">
        {error ? (
          <p className="text-xs text-red-600">Erro ao carregar: {(error as Error).message}</p>
        ) : (data?.rows.length ?? 0) === 0 ? (
          <p className="text-center text-xs text-slate-400 py-8">{isFetching ? "Carregando..." : "Nenhuma OSR."}</p>
        ) : (
          data!.rows.map((o) => <OsrCard key={o.id} ordem={o} onClick={() => onAbrir(o.id)} />)
        )}
      </div>
      {totalPaginas > 1 && (
        <div className="p-2 border-t flex items-center justify-between text-[11px] text-slate-500">
          <span>
            {pagina + 1}/{totalPaginas}
          </span>
          <div className="flex gap-1">
            <Button variant="outline" size="sm" className="h-7 text-[11px]" disabled={pagina === 0} onClick={() => setPagina((p) => p - 1)}>
              Anterior
            </Button>
            <Button
              variant="outline"
              size="sm"
              className="h-7 text-[11px]"
              disabled={pagina >= totalPaginas - 1}
              onClick={() => setPagina((p) => p + 1)}
            >
              Próxima
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}

/** Painel em 3 colunas (Pendente / Em Andamento / Concluída), 15 OSR por página em cada. */
export function OsrPainel({ onAbrirOrdem }: { onAbrirOrdem: (id: string) => void }) {
  const [busca, setBusca] = useState("");
  const [termo, setTermo] = useState("");

  useEffect(() => {
    const t = setTimeout(() => setTermo(busca.trim()), 300);
    return () => clearTimeout(t);
  }, [busca]);

  return (
    <div className="space-y-4">
      <div className="relative w-full md:w-96">
        <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
        <Input
          value={busca}
          onChange={(e) => setBusca(e.target.value)}
          placeholder="Buscar por nº da OSR ou cliente..."
          className="pl-9 bg-white"
        />
      </div>
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-4">
        {OSR_STATUS_PAINEL.map((s) => (
          // key com o termo: nova busca remonta a coluna e volta para a página 1
          <ColunaStatus key={`${s}|${termo}`} status={s} termo={termo} onAbrir={onAbrirOrdem} />
        ))}
      </div>
    </div>
  );
}
