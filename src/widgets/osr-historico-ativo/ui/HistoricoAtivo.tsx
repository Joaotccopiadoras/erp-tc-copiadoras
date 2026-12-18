import { useMemo } from "react";
import { Loader2, Search } from "lucide-react";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData } from "@/shared/lib/format";
import {
  NumeroSerieTag,
  ORIGEM_CARCACA_LABEL,
  OsrAtivoStatusBadge,
  SemCondicoesBadge,
  TipoItemBadge,
  buscarAtivos,
  descricaoAtivo,
  type OsrAtivo,
} from "@/entities/osr";
import { FichaAtivo } from "./FichaAtivo";
import { RodapePaginas } from "./RodapePaginas";

interface Props {
  ativoSelecionadoId: string | null;
  onSelecionarAtivo: (id: string | null) => void;
  onAbrirOrdem: (ordemId: string) => void;
}

/** Lista paginada de ativos + histórico de reincidência e descarte do ativo selecionado. */
export function HistoricoAtivo({ ativoSelecionadoId, onSelecionarAtivo, onAbrirOrdem }: Props) {
  const fetcher = useMemo(() => buscarAtivos(true), []);
  const busca = usePaginatedSearch<OsrAtivo>({ queryKey: ["osr", "ativos", "lista"], fetcher });

  return (
    <div className="space-y-4">
      {ativoSelecionadoId && (
        <FichaAtivo ativoId={ativoSelecionadoId} onFechar={() => onSelecionarAtivo(null)} onAbrirOrdem={onAbrirOrdem} />
      )}

      <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
        <div className="p-4 border-b bg-slate-50 flex flex-wrap items-center justify-between gap-3">
          <h3 className="font-bold text-slate-700 flex items-center gap-2">
            Ativos recondicionáveis
            <span className="text-xs font-bold text-slate-500 flex items-center gap-1">
              {busca.carregando && <Loader2 className="w-3 h-3 animate-spin" />}
              {busca.total}
            </span>
          </h3>
          <div className="relative w-full md:w-80">
            <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
            <Input
              value={busca.termo}
              onChange={(e) => busca.setTermo(e.target.value)}
              placeholder="Nº de série, nº original, patrimônio, descrição..."
              className="pl-9 bg-white"
            />
          </div>
        </div>
        <div className="hidden md:block overflow-x-auto">
        <table className="w-full text-left text-sm border-collapse">
          <thead>
            <tr className="bg-slate-100 text-slate-500 text-[10px] uppercase tracking-wider">
              <th className="p-3">Nº de série</th>
              <th className="p-3">Descrição</th>
              <th className="p-3">Tipo</th>
              <th className="p-3">Origem</th>
              <th className="p-3">Cliente</th>
              <th className="p-3">Cadastro</th>
              <th className="p-3 text-center">Status</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-100">
            {busca.rows.length === 0 ? (
              <tr>
                <td colSpan={7} className="p-10 text-center text-slate-400">
                  {busca.carregando ? <Loader2 className="w-5 h-5 animate-spin mx-auto" /> : "Nenhum ativo encontrado."}
                </td>
              </tr>
            ) : (
              busca.rows.map((a) => (
                <tr
                  key={a.id}
                  onClick={() => onSelecionarAtivo(a.id)}
                  className={`cursor-pointer hover:bg-indigo-50/50 ${a.id === ativoSelecionadoId ? "bg-indigo-50" : ""}`}
                >
                  <td className="p-3">
                    <NumeroSerieTag numero={a.numero_serie} />
                  </td>
                  <td className="p-3 font-semibold text-slate-700">{descricaoAtivo(a)}</td>
                  <td className="p-3">
                    <TipoItemBadge tipo={a.tipo_item} />
                  </td>
                  <td className="p-3 text-xs">{ORIGEM_CARCACA_LABEL[a.origem_carcaca]}</td>
                  <td className="p-3 text-xs text-slate-600">{a.cliente?.nome_fantasia || a.cliente?.razao_social || "Estoque próprio"}</td>
                  <td className="p-3 text-xs text-slate-600">{formatarData(a.criado_em)}</td>
                  <td className="p-3 text-center space-y-1">
                    <OsrAtivoStatusBadge status={a.status} />
                    <div>
                      <SemCondicoesBadge ativo={a} />
                    </div>
                  </td>
                </tr>
              ))
            )}
          </tbody>
        </table>
        </div>

        {/* Celular: cards */}
        <div className="md:hidden p-3 space-y-2">
          {busca.rows.length === 0 ? (
            <p className="p-6 text-center text-sm text-slate-400">
              {busca.carregando ? "Carregando..." : "Nenhum ativo encontrado."}
            </p>
          ) : (
            busca.rows.map((a) => (
              <button
                key={a.id}
                type="button"
                onClick={() => onSelecionarAtivo(a.id)}
                className={`w-full text-left p-3 rounded-xl border shadow-sm space-y-1 ${
                  a.id === ativoSelecionadoId ? "bg-indigo-50 border-indigo-200" : "bg-white border-slate-200"
                }`}
              >
                <div className="flex items-center justify-between gap-2">
                  <NumeroSerieTag numero={a.numero_serie} />
                  <OsrAtivoStatusBadge status={a.status} />
                </div>
                <p className="font-semibold text-sm text-slate-700 truncate">{descricaoAtivo(a)}</p>
                <p className="text-[11px] text-slate-500">
                  {a.cliente?.nome_fantasia || a.cliente?.razao_social || "Estoque próprio"} · {formatarData(a.criado_em)}
                </p>
              </button>
            ))
          )}
        </div>

        <RodapePaginas busca={busca} />
      </div>
    </div>
  );
}
