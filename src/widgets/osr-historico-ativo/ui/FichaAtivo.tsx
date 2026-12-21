import { useMemo } from "react";
import { useQuery } from "@tanstack/react-query";
import { AlertTriangle, Ban, History, Loader2, Search, X } from "lucide-react";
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
  PropriedadeCarcacaBadge,
  ReincidenciaBadge,
  SemCondicoesBadge,
  TipoItemBadge,
  buscarAtivo,
  buscarHistoricoAtivo,
  buscarReincidencia,
  descricaoAtivo,
  formatarNumeroOsr,
  formatarQuantidade,
  usePodeVerCustosOsr,
  type OsrAtivo,
  type OsrHistoricoItem,
} from "@/entities/osr";
import { DescartarAtivoForm } from "@/features/osr-descartar-ativo";
import { ImprimirEtiquetaButton } from "@/features/osr-etiqueta";
import { RodapePaginas } from "./RodapePaginas";

interface Props {
  ativoId: string;
  onAbrirOrdem: (ordemId: string) => void;
  /** Mostra o botão de fechar (aba Ativos & Histórico). */
  onFechar?: () => void;
}

function nomeCliente(a: OsrAtivo): string {
  const c = a.cliente;
  if (!c) return "Estoque próprio";
  const codigo = c.codigo_sequencial != null ? `${String(c.codigo_sequencial).padStart(4, "0")} · ` : "";
  return codigo + (c.nome_fantasia || c.razao_social);
}

function ChipsInsumos({ h }: { h: OsrHistoricoItem }) {
  if (!h.insumos || h.insumos.length === 0) return <span className="text-slate-400">—</span>;
  return (
    <div className="flex flex-wrap gap-1">
      {h.insumos.map((i) => (
        <span key={i.id} className="px-1.5 py-0.5 rounded bg-amber-50 border border-amber-200 text-amber-800 text-[11px]">
          {i.produto?.nome ?? i.produto_nome ?? "Insumo"} · {formatarQuantidade(i.quantidade, i.unidade_medida)}
        </span>
      ))}
    </div>
  );
}

/**
 * Ficha completa do ativo: nº de série por segmento, dados da carcaça, avisos de
 * descarte/sem condições, etiqueta e histórico de OSRs paginado no servidor (15)
 * com as peças/insumos trocados em cada passagem. Responsiva para a bancada.
 */
export function FichaAtivo({ ativoId, onAbrirOrdem, onFechar }: Props) {
  const podeVerCustos = usePodeVerCustosOsr();
  const { data: ativo, isLoading, error } = useQuery({
    queryKey: ["osr", "ativo", ativoId],
    queryFn: () => buscarAtivo(ativoId),
  });
  const fetcherHistorico = useMemo(() => buscarHistoricoAtivo(ativoId), [ativoId]);
  const historico = usePaginatedSearch<OsrHistoricoItem>({
    queryKey: ["osr", "historico-ativo", ativoId],
    fetcher: fetcherHistorico,
  });
  const { data: reinc } = useQuery({
    queryKey: ["osr", "reincidencia", [ativoId]],
    queryFn: () => buscarReincidencia([ativoId]),
  });
  const dadosReinc = reinc?.[ativoId];

  if (error) return <p className="text-sm text-red-600 p-4">Erro ao carregar o ativo: {(error as Error).message}</p>;
  if (isLoading || !ativo) return <Loader2 className="w-5 h-5 animate-spin mx-auto my-8 text-slate-400" />;

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
      {/* Cabeçalho */}
      <div className="p-4 border-b bg-slate-50 space-y-3">
        <div className="flex items-start justify-between gap-3">
          <div className="space-y-2 min-w-0">
            <NumeroSerieTag numero={ativo.numero_serie} grande />
            <p className="font-bold text-slate-800 text-base sm:text-lg leading-tight break-words">{descricaoAtivo(ativo)}</p>
          </div>
          {onFechar && (
            <Button variant="ghost" size="icon" onClick={onFechar} className="shrink-0">
              <X className="w-4 h-4" />
            </Button>
          )}
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <OsrAtivoStatusBadge status={ativo.status} />
          <TipoItemBadge tipo={ativo.tipo_item} />
          <PropriedadeCarcacaBadge propriedade={ativo.propriedade_carcaca} />
          <SemCondicoesBadge ativo={ativo} />
          <ReincidenciaBadge dados={dadosReinc} />
        </div>

        <dl className="grid grid-cols-1 sm:grid-cols-2 gap-x-4 gap-y-1.5 text-sm">
          <div className="flex gap-2 min-w-0">
            <dt className="text-slate-500 shrink-0">Origem da carcaça:</dt>
            <dd className="font-semibold text-slate-700">{ORIGEM_CARCACA_LABEL[ativo.origem_carcaca]}</dd>
          </div>
          <div className="flex gap-2 min-w-0">
            <dt className="text-slate-500 shrink-0">Cliente de origem:</dt>
            <dd className="font-semibold text-slate-700 truncate" title={nomeCliente(ativo)}>
              {nomeCliente(ativo)}
            </dd>
          </div>
          {ativo.numero_serie_original && (
            <div className="flex gap-2 min-w-0">
              <dt className="text-slate-500 shrink-0">Nº original:</dt>
              <dd className="font-mono text-slate-700 break-all">{ativo.numero_serie_original}</dd>
            </div>
          )}
          {ativo.patrimonio && (
            <div className="flex gap-2 min-w-0">
              <dt className="text-slate-500 shrink-0">Patrimônio:</dt>
              <dd className="text-slate-700">{ativo.patrimonio}</dd>
            </div>
          )}
          <div className="flex gap-2 min-w-0">
            <dt className="text-slate-500 shrink-0">Cadastro:</dt>
            <dd className="text-slate-700">{formatarData(ativo.criado_em)}</dd>
          </div>
          {dadosReinc && (
            <div className="flex gap-2 min-w-0">
              <dt className="text-slate-500 shrink-0">Recondicionamentos:</dt>
              <dd className="font-semibold text-slate-700">{dadosReinc.recondicionamentos_concluidos} concluído(s)</dd>
            </div>
          )}
        </dl>

        <ImprimirEtiquetaButton ativo={ativo} mostrarContador tamanho="default" />
      </div>

      {/* Avisos */}
      <div className="px-4 pt-4 space-y-2 empty:hidden">
        {dadosReinc && dadosReinc.osr_ultimos_90d >= LIMITE_REINCIDENCIA_90D && (
          <p className="text-sm bg-red-50 border border-red-200 text-red-700 rounded-lg p-3 flex gap-2">
            <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>
              Reincidência: {dadosReinc.osr_ultimos_90d} OSR nos últimos 90 dias ({dadosReinc.defeitos_distintos} defeito(s)
              distinto(s)). Avalie o descarte.
            </span>
          </p>
        )}
        {ativo.status === "Descartado" && (
          <p className="text-sm bg-red-50 border border-red-200 text-red-700 rounded-lg p-3 flex gap-2">
            <Ban className="w-4 h-4 shrink-0 mt-0.5" />
            <span>
              <strong>Descartado para reciclagem</strong> em {formatarData(ativo.data_descarte)} por{" "}
              {ativo.descartado_por || "—"}: {ativo.motivo_descarte}
            </span>
          </p>
        )}
        {ativo.status !== "Descartado" && ativo.sem_condicoes_novo_recond && (
          <p className="text-sm bg-orange-50 border border-orange-200 text-orange-800 rounded-lg p-3 flex gap-2">
            <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>
              <strong>Sem condições para novos recondicionamentos:</strong> {ativo.motivo_sem_condicoes}. Este ativo não
              pode entrar em nova OSR.
            </span>
          </p>
        )}
        {ativo.status === "Disponível" && <DescartarAtivoForm ativoId={ativo.id} rotulo="Descartar para reciclagem" />}
        {ativo.status === "Em Recondicionamento" && (
          <p className="text-[11px] text-slate-500">
            Ativo em recondicionamento: o descarte deve ser feito no item da OSR aberta.
          </p>
        )}
      </div>

      {/* Histórico */}
      <div className="p-4 pb-0 space-y-2">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-2">
          <h4 className="text-xs font-black uppercase text-slate-500 flex items-center gap-1">
            <History className="w-3 h-3" /> Histórico de recondicionamentos ({historico.total})
            {historico.carregando && <Loader2 className="w-3 h-3 animate-spin" />}
          </h4>
          <div className="relative w-full md:w-72">
            <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
            <Input
              value={historico.termo}
              onChange={(e) => historico.setTermo(e.target.value)}
              placeholder="Serviço, defeito ou laudo..."
              className="pl-9 h-10 md:h-8 bg-white text-sm"
            />
          </div>
        </div>
      </div>

      {historico.rows.length === 0 ? (
        <p className="p-6 text-center text-sm text-slate-400">
          {historico.carregando ? "Carregando..." : "Nenhum registro encontrado."}
        </p>
      ) : (
        <>
          {/* Computador: tabela */}
          <div className="hidden md:block overflow-x-auto px-4 pt-2">
            <table className="w-full text-left text-sm border-collapse">
              <thead>
                <tr className="bg-slate-100 text-slate-500 text-[10px] uppercase">
                  <th className="p-2">OSR</th>
                  <th className="p-2">Abertura</th>
                  <th className="p-2">Técnico</th>
                  <th className="p-2 text-center">1º recond.</th>
                  <th className="p-2">Defeito</th>
                  <th className="p-2">Serviço</th>
                  <th className="p-2">Peças/insumos utilizados</th>
                  {podeVerCustos && <th className="p-2 text-right">Custo M.O.</th>}
                  <th className="p-2 text-center">Status</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {historico.rows.map((h) => (
                  <tr key={h.id} className="hover:bg-slate-50 align-top">
                    <td className="p-2">
                      {h.ordem && (
                        <button
                          className="font-mono font-bold text-indigo-600 hover:underline"
                          onClick={() => onAbrirOrdem(h.ordem!.id)}
                        >
                          {formatarNumeroOsr(h.ordem.numero_osr)}
                        </button>
                      )}
                    </td>
                    <td className="p-2 text-slate-600">{formatarData(h.ordem?.data_abertura)}</td>
                    <td className="p-2 text-slate-600">{h.ordem?.tecnico?.sigla_tecnico ?? "—"}</td>
                    <td className="p-2 text-center text-xs font-bold">{h.primeiro_recondicionamento ?? "—"}</td>
                    <td className="p-2 text-xs">{h.defeito?.descricao || h.defeito_relatado || "—"}</td>
                    <td className="p-2 text-xs">{h.servico_executado || "—"}</td>
                    <td className="p-2 text-xs">
                      <ChipsInsumos h={h} />
                    </td>
                    {podeVerCustos && (
                      <td className="p-2 text-right text-xs">
                        {h.custo_mao_obra != null ? formatarMoeda(h.custo_mao_obra) : "—"}
                      </td>
                    )}
                    <td className="p-2 text-center">
                      <OsrItemStatusBadge status={h.status} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {/* Celular: cartões */}
          <div className="md:hidden p-3 space-y-2">
            {historico.rows.map((h) => (
              <div key={h.id} className="rounded-xl border bg-white p-3 space-y-2 shadow-sm">
                <div className="flex items-center justify-between gap-2">
                  {h.ordem ? (
                    <button
                      className="font-mono font-bold text-indigo-600 text-base py-1"
                      onClick={() => onAbrirOrdem(h.ordem!.id)}
                    >
                      {formatarNumeroOsr(h.ordem.numero_osr)}
                    </button>
                  ) : (
                    <span />
                  )}
                  <OsrItemStatusBadge status={h.status} />
                </div>
                <p className="text-xs text-slate-500">
                  {formatarData(h.ordem?.data_abertura)} · Técnico {h.ordem?.tecnico?.sigla_tecnico ?? "—"} · 1º recond.{" "}
                  {h.primeiro_recondicionamento ?? "—"}
                </p>
                {(h.defeito?.descricao || h.defeito_relatado) && (
                  <p className="text-sm">
                    <strong className="text-slate-600">Defeito:</strong> {h.defeito?.descricao || h.defeito_relatado}
                  </p>
                )}
                {h.servico_executado && (
                  <p className="text-sm">
                    <strong className="text-slate-600">Serviço:</strong> {h.servico_executado}
                  </p>
                )}
                <div className="text-sm space-y-1">
                  <strong className="text-slate-600 text-xs">Peças/insumos trocados:</strong>
                  <ChipsInsumos h={h} />
                </div>
                {podeVerCustos && h.custo_mao_obra != null && (
                  <p className="text-xs text-slate-500">Mão de obra: {formatarMoeda(h.custo_mao_obra)}</p>
                )}
              </div>
            ))}
          </div>
        </>
      )}

      <RodapePaginas busca={historico} />
    </div>
  );
}
