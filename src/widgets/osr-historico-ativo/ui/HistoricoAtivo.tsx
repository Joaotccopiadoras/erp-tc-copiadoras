import { useMemo } from "react";
import { useQuery } from "@tanstack/react-query";
import { History, Loader2, Search, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData, formatarMoeda } from "@/shared/lib/format";
import {
  LIMITE_REINCIDENCIA_90D,
  NumeroSerieTag,
  ORIGEM_CARCACA_LABEL,
  OsrAtivoStatusBadge,
  OsrItemStatusBadge,
  ReincidenciaBadge,
  SemCondicoesBadge,
  TipoItemBadge,
  buscarAtivo,
  buscarAtivos,
  buscarReincidencia,
  descricaoAtivo,
  formatarNumeroOsr,
  listarHistoricoAtivo,
  type OsrAtivo,
} from "@/entities/osr";
import { DescartarAtivoForm } from "@/features/osr-descartar-ativo";

interface Props {
  ativoSelecionadoId: string | null;
  onSelecionarAtivo: (id: string | null) => void;
  onAbrirOrdem: (ordemId: string) => void;
}

function DetalheAtivo({ ativoId, onFechar, onAbrirOrdem }: { ativoId: string; onFechar: () => void; onAbrirOrdem: (id: string) => void }) {
  const { data: ativo, isLoading } = useQuery({ queryKey: ["osr", "ativo", ativoId], queryFn: () => buscarAtivo(ativoId) });
  const { data: historico } = useQuery({
    queryKey: ["osr", "historico-ativo", ativoId],
    queryFn: () => listarHistoricoAtivo(ativoId),
  });
  const { data: reinc } = useQuery({
    queryKey: ["osr", "reincidencia", [ativoId]],
    queryFn: () => buscarReincidencia([ativoId]),
  });
  const dadosReinc = reinc?.[ativoId];

  if (isLoading || !ativo) return <Loader2 className="w-5 h-5 animate-spin mx-auto my-8 text-slate-400" />;

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
      <div className="p-4 border-b bg-slate-50 flex items-start justify-between gap-3">
        <div className="space-y-1">
          <p className="font-bold text-slate-800 flex flex-wrap items-center gap-2">
            {descricaoAtivo(ativo)} <TipoItemBadge tipo={ativo.tipo_item} />
          </p>
          <div className="flex flex-wrap items-center gap-2 text-xs text-slate-500">
            <NumeroSerieTag numero={ativo.numero_serie} />
            <span>Carcaça {ORIGEM_CARCACA_LABEL[ativo.origem_carcaca]}</span>
            {ativo.numero_serie_original && <span className="font-mono">Orig. {ativo.numero_serie_original}</span>}
            {ativo.patrimonio && <span>Patr. {ativo.patrimonio}</span>}
            <span>Cliente: {ativo.cliente?.nome_fantasia || ativo.cliente?.razao_social || "Estoque próprio"}</span>
            <OsrAtivoStatusBadge status={ativo.status} />
            <SemCondicoesBadge ativo={ativo} />
            <ReincidenciaBadge dados={dadosReinc} />
            {dadosReinc && (
              <span className="font-semibold text-slate-600">
                {dadosReinc.recondicionamentos_concluidos} recondicionamento(s) concluído(s)
              </span>
            )}
          </div>
        </div>
        <Button variant="ghost" size="icon" onClick={onFechar}>
          <X className="w-4 h-4" />
        </Button>
      </div>

      {dadosReinc && dadosReinc.osr_ultimos_90d >= LIMITE_REINCIDENCIA_90D && (
        <p className="mx-4 mt-4 text-xs bg-red-50 border border-red-200 text-red-700 rounded-lg p-3">
          Reincidência: {dadosReinc.osr_ultimos_90d} OSR nos últimos 90 dias ({dadosReinc.defeitos_distintos} defeito(s)
          distinto(s)). Avalie o descarte.
        </p>
      )}

      {ativo.status === "Descartado" ? (
        <p className="mx-4 mt-4 text-xs bg-red-50 border border-red-100 text-red-700 rounded-lg p-3">
          <strong>Descartado para reciclagem</strong> em {formatarData(ativo.data_descarte)} por{" "}
          {ativo.descartado_por || "—"}: {ativo.motivo_descarte}
        </p>
      ) : ativo.status === "Disponível" ? (
        <div className="px-4 pt-4 space-y-2">
          {ativo.sem_condicoes_novo_recond && (
            <p className="text-xs bg-orange-50 border border-orange-200 text-orange-800 rounded-lg p-3">
              <strong>Sem condições para novos recondicionamentos:</strong> {ativo.motivo_sem_condicoes}. Este ativo
              não pode entrar em nova OSR.
            </p>
          )}
          <DescartarAtivoForm ativoId={ativo.id} rotulo="Descartar para reciclagem" />
        </div>
      ) : (
        <p className="mx-4 mt-4 text-[11px] text-slate-500">
          Ativo em recondicionamento: o descarte deve ser feito no item da OSR aberta.
        </p>
      )}

      <div className="p-4">
        <h4 className="text-xs font-black uppercase text-slate-500 mb-2 flex items-center gap-1">
          <History className="w-3 h-3" /> Histórico de recondicionamentos ({historico?.length ?? 0})
        </h4>
        <table className="w-full text-left text-sm border-collapse">
          <thead>
            <tr className="bg-slate-100 text-slate-500 text-[10px] uppercase">
              <th className="p-2">OSR</th>
              <th className="p-2">Abertura</th>
              <th className="p-2">Técnico</th>
              <th className="p-2 text-center">1º recond.</th>
              <th className="p-2">Defeito</th>
              <th className="p-2">Serviço</th>
              <th className="p-2 text-right">Custo M.O.</th>
              <th className="p-2 text-center">Status</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-100">
            {(historico ?? []).map((h) => (
              <tr key={h.id} className="hover:bg-slate-50">
                <td className="p-2">
                  {h.ordem && (
                    <button className="font-mono font-bold text-indigo-600 hover:underline" onClick={() => onAbrirOrdem(h.ordem!.id)}>
                      {formatarNumeroOsr(h.ordem.numero_osr)}
                    </button>
                  )}
                </td>
                <td className="p-2 text-slate-600">{formatarData(h.ordem?.data_abertura)}</td>
                <td className="p-2 text-slate-600">{h.ordem?.tecnico?.sigla_tecnico ?? "—"}</td>
                <td className="p-2 text-center text-xs font-bold">{h.primeiro_recondicionamento ?? "—"}</td>
                <td className="p-2 text-xs">{h.defeito?.descricao || h.defeito_relatado || "—"}</td>
                <td className="p-2 text-xs">{h.servico_executado || "—"}</td>
                <td className="p-2 text-right text-xs">{h.custo_mao_obra != null ? formatarMoeda(h.custo_mao_obra) : "—"}</td>
                <td className="p-2 text-center">
                  <OsrItemStatusBadge status={h.status} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

/** Lista paginada de ativos + histórico de reincidência e descarte do ativo selecionado. */
export function HistoricoAtivo({ ativoSelecionadoId, onSelecionarAtivo, onAbrirOrdem }: Props) {
  const fetcher = useMemo(() => buscarAtivos(true), []);
  const busca = usePaginatedSearch<OsrAtivo>({ queryKey: ["osr", "ativos", "lista"], fetcher });

  return (
    <div className="space-y-4">
      {ativoSelecionadoId && (
        <DetalheAtivo ativoId={ativoSelecionadoId} onFechar={() => onSelecionarAtivo(null)} onAbrirOrdem={onAbrirOrdem} />
      )}

      <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
        <div className="p-4 border-b bg-slate-50 flex flex-wrap items-center justify-between gap-3">
          <h3 className="font-bold text-slate-700">Ativos recondicionáveis</h3>
          <div className="relative w-80">
            <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
            <Input
              value={busca.termo}
              onChange={(e) => busca.setTermo(e.target.value)}
              placeholder="Nº de série, nº original, patrimônio, descrição..."
              className="pl-9 bg-white"
            />
          </div>
        </div>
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
        {busca.totalPaginas > 1 && (
          <div className="p-3 border-t flex items-center justify-between bg-slate-50 text-sm">
            <span className="text-slate-500">
              Página <strong className="text-slate-800">{busca.pagina + 1}</strong> de {busca.totalPaginas}
            </span>
            <div className="flex gap-2">
              <Button variant="outline" size="sm" onClick={busca.paginaAnterior} disabled={busca.pagina === 0}>
                Anterior
              </Button>
              <Button variant="outline" size="sm" onClick={busca.proximaPagina} disabled={busca.pagina >= busca.totalPaginas - 1}>
                Próxima
              </Button>
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
