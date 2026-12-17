import { useEffect, useMemo, useState } from "react";
import { keepPreviousData, useQuery } from "@tanstack/react-query";
import { ArrowLeft, Ban, Calendar, HardHat, Layers, Loader2, Search, SlidersHorizontal, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Switch } from "@/shared/components/ui/switch";
import { PAGE_SIZE } from "@/shared/hooks/usePaginatedSearch";
import { formatarData } from "@/shared/lib/format";
import {
  OsrPrioridadeBadge,
  OsrStatusBadge,
  buscarOrdensFinalizadas,
  formatarNumeroOsr,
  type FiltrosOrdensFinalizadas,
  type OsrOrdemBusca,
} from "@/entities/osr";

interface Props {
  onAbrirOrdem: (id: string) => void;
  onVoltar: () => void;
}

const FILTROS_INICIAIS: FiltrosOrdensFinalizadas = { incluirCanceladas: false, de: "", ate: "" };

function nomeClienteLinha(o: OsrOrdemBusca) {
  return o.cliente_nome ? `${String(o.cliente_codigo ?? 0).padStart(4, "0")} · ${o.cliente_nome}` : "Estoque próprio (0000)";
}

function tecnicoLinha(o: OsrOrdemBusca) {
  return o.tecnico_nome ? `${o.tecnico_sigla ?? "--"} · ${o.tecnico_nome}` : "Sem técnico";
}

/**
 * Grade ampla de OSR concluídas (e, opcionalmente, canceladas), paginada no servidor (15 por página),
 * com busca direta por nº da OSR, cliente, técnico ou nº de série e filtro de período.
 */
export function OsrGradeFinalizadas({ onAbrirOrdem, onVoltar }: Props) {
  const [busca, setBusca] = useState("");
  const [termo, setTermo] = useState("");
  const [filtros, setFiltros] = useState<FiltrosOrdensFinalizadas>(FILTROS_INICIAIS);
  const [pagina, setPagina] = useState(0);
  const [filtrosAbertos, setFiltrosAbertos] = useState(false);

  useEffect(() => {
    const t = setTimeout(() => {
      setTermo(busca.trim());
      setPagina(0);
    }, 300);
    return () => clearTimeout(t);
  }, [busca]);

  const alterarFiltro = (patch: Partial<FiltrosOrdensFinalizadas>) => {
    setFiltros((f) => ({ ...f, ...patch }));
    setPagina(0);
  };

  const fetcher = useMemo(() => buscarOrdensFinalizadas(filtros), [filtros]);
  const { data, isFetching, error } = useQuery({
    queryKey: ["osr", "finalizadas", filtros, termo, pagina],
    queryFn: () => fetcher({ termo, from: pagina * PAGE_SIZE, to: pagina * PAGE_SIZE + PAGE_SIZE - 1 }),
    placeholderData: keepPreviousData,
    staleTime: 30_000,
  });

  const total = data?.total ?? 0;
  const totalPaginas = Math.max(1, Math.ceil(total / PAGE_SIZE));
  const rows = data?.rows ?? [];
  const periodoInvalido = !!filtros.de && !!filtros.ate && filtros.de > filtros.ate;
  const temFiltro = filtros.incluirCanceladas || !!filtros.de || !!filtros.ate;

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden animate-in fade-in duration-200">
      <div className="p-3 sm:p-4 border-b bg-slate-50 flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Button variant="ghost" size="icon" onClick={onVoltar} title="Voltar ao painel">
            <ArrowLeft className="w-4 h-4" />
          </Button>
          <h3 className="font-bold text-slate-700">
            OSR {filtros.incluirCanceladas ? "concluídas e canceladas" : "concluídas"}
          </h3>
          <span className="text-xs font-bold text-slate-500 flex items-center gap-1">
            {isFetching && <Loader2 className="w-3 h-3 animate-spin" />}
            {total}
          </span>
        </div>
        <Button
          variant="outline"
          size="sm"
          onClick={() => setFiltrosAbertos((v) => !v)}
          className={`md:hidden gap-1 ${temFiltro ? "border-indigo-300 text-indigo-700" : ""}`}
        >
          <SlidersHorizontal className="w-4 h-4" /> Filtros
        </Button>
      </div>

      {/* Busca + filtros (acordeão no celular) */}
      <div className="p-3 sm:p-4 border-b space-y-3 md:space-y-0 md:flex md:flex-wrap md:items-end md:gap-4">
        <div className="relative w-full md:w-96">
          <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
          <Input
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
            placeholder="Nº da OSR, cliente, técnico ou nº de série..."
            className="pl-9 bg-white"
          />
        </div>
        <div className={`${filtrosAbertos ? "grid" : "hidden"} md:flex grid-cols-2 gap-3 md:items-end`}>
          <div className="space-y-1">
            <label className="text-[11px] font-bold text-slate-500 uppercase">De</label>
            <Input type="date" value={filtros.de} onChange={(e) => alterarFiltro({ de: e.target.value })} className="bg-white" />
          </div>
          <div className="space-y-1">
            <label className="text-[11px] font-bold text-slate-500 uppercase">Até</label>
            <Input type="date" value={filtros.ate} onChange={(e) => alterarFiltro({ ate: e.target.value })} className="bg-white" />
          </div>
          <label className="col-span-2 flex items-center gap-2 text-sm font-medium text-slate-700 md:pb-2 cursor-pointer">
            <Switch
              checked={filtros.incluirCanceladas}
              onCheckedChange={(v) => alterarFiltro({ incluirCanceladas: v })}
            />
            Incluir canceladas
          </label>
          {temFiltro && (
            <Button
              variant="ghost"
              size="sm"
              onClick={() => {
                setFiltros(FILTROS_INICIAIS);
                setPagina(0);
              }}
              className="col-span-2 gap-1 text-slate-500 md:mb-1"
            >
              <X className="w-4 h-4" /> Limpar filtros
            </Button>
          )}
        </div>
        {periodoInvalido && <p className="text-xs text-red-600 w-full">A data inicial é posterior à data final.</p>}
      </div>

      {error ? (
        <p className="p-6 text-sm text-red-600">Erro ao carregar: {(error as Error).message}</p>
      ) : rows.length === 0 ? (
        <p className="p-10 text-center text-sm text-slate-400">{isFetching ? "Carregando..." : "Nenhuma OSR encontrada."}</p>
      ) : (
        <>
          {/* Desktop: tabela */}
          <div className="hidden md:block overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="bg-slate-50 text-[11px] uppercase text-slate-500">
                <tr>
                  <th className="text-left font-bold px-4 py-2">OSR</th>
                  <th className="text-left font-bold px-4 py-2">Cliente</th>
                  <th className="text-left font-bold px-4 py-2">Técnico</th>
                  <th className="text-center font-bold px-4 py-2">Itens</th>
                  <th className="text-left font-bold px-4 py-2">Abertura</th>
                  <th className="text-left font-bold px-4 py-2">Finalização</th>
                  <th className="text-left font-bold px-4 py-2">Status</th>
                </tr>
              </thead>
              <tbody className="divide-y">
                {rows.map((o) => (
                  <tr
                    key={o.id}
                    onClick={() => onAbrirOrdem(o.id)}
                    className="cursor-pointer hover:bg-indigo-50/50 transition-colors"
                  >
                    <td className="px-4 py-2 font-mono font-bold text-slate-700 whitespace-nowrap">
                      {formatarNumeroOsr(o.numero_osr)}
                      <span className="ml-2 align-middle">
                        <OsrPrioridadeBadge prioridade={o.prioridade} />
                      </span>
                    </td>
                    <td className="px-4 py-2 max-w-[260px] truncate" title={nomeClienteLinha(o)}>
                      {nomeClienteLinha(o)}
                    </td>
                    <td className="px-4 py-2 whitespace-nowrap">{tecnicoLinha(o)}</td>
                    <td className="px-4 py-2 text-center">{o.total_itens}</td>
                    <td className="px-4 py-2 whitespace-nowrap">{formatarData(o.data_abertura)}</td>
                    <td className="px-4 py-2 whitespace-nowrap">{formatarData(o.data_finalizacao)}</td>
                    <td className="px-4 py-2">
                      <OsrStatusBadge status={o.status} />
                      {o.status === "Cancelada" && o.motivo_cancelamento && (
                        <p className="text-[11px] text-red-600 truncate max-w-[220px]" title={o.motivo_cancelamento}>
                          {o.motivo_cancelamento}
                        </p>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {/* Celular: cards */}
          <div className="md:hidden p-3 space-y-2">
            {rows.map((o) => (
              <button
                key={o.id}
                type="button"
                onClick={() => onAbrirOrdem(o.id)}
                className="w-full text-left bg-white p-3 rounded-xl border border-slate-200 shadow-sm active:bg-slate-50 space-y-2"
              >
                <div className="flex items-center justify-between gap-2">
                  <span className="text-xs font-black font-mono text-slate-600">{formatarNumeroOsr(o.numero_osr)}</span>
                  <OsrStatusBadge status={o.status} />
                </div>
                <p className="font-bold text-sm text-slate-800 line-clamp-1">{nomeClienteLinha(o)}</p>
                <div className="flex flex-wrap gap-x-3 gap-y-1 text-[11px] text-slate-500">
                  <span className="flex items-center gap-1">
                    <HardHat className="w-3 h-3" /> {tecnicoLinha(o)}
                  </span>
                  <span className="flex items-center gap-1">
                    <Layers className="w-3 h-3" /> {o.total_itens} item(ns)
                  </span>
                  <span className="flex items-center gap-1">
                    <Calendar className="w-3 h-3" /> {formatarData(o.data_finalizacao)}
                  </span>
                </div>
                {o.status === "Cancelada" && o.motivo_cancelamento && (
                  <p className="text-[11px] text-red-600 flex items-start gap-1">
                    <Ban className="w-3 h-3 mt-0.5 shrink-0" /> {o.motivo_cancelamento}
                  </p>
                )}
              </button>
            ))}
          </div>
        </>
      )}

      <div className="p-3 border-t flex items-center justify-between text-xs text-slate-500">
        <span>
          Página {pagina + 1} de {totalPaginas} · {total} registro(s)
        </span>
        <div className="flex gap-2">
          <Button variant="outline" size="sm" disabled={pagina === 0 || isFetching} onClick={() => setPagina((p) => p - 1)}>
            Anterior
          </Button>
          <Button
            variant="outline"
            size="sm"
            disabled={pagina >= totalPaginas - 1 || isFetching}
            onClick={() => setPagina((p) => p + 1)}
          >
            Próxima
          </Button>
        </div>
      </div>
    </div>
  );
}
