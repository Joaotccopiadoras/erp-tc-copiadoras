import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { Ban, Building2, ClipboardList, Clock, HardHat, Loader2, Pencil, Plus, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { formatarData, formatarDataHora, formatarMoeda } from "@/shared/lib/format";
import {
  NumeroSerieTag,
  ORIGEM_CARCACA_LABEL,
  OsrItemStatusBadge,
  OsrStatusBadge,
  PropriedadeCarcacaBadge,
  ReincidenciaBadge,
  SemCondicoesBadge,
  TipoItemBadge,
  buscarOrdemDetalhe,
  buscarReincidencia,
  caminhoFichaAtivo,
  descricaoAtivo,
  formatarNumeroOsr,
  listarCustosItens,
  listarFichasAtivasPorOrigem,
  listarInsumosDaOrdem,
  ordemAberta,
  usePodeVerCustosOsr,
  type OsrItemInsumo,
} from "@/entities/osr";
import { AcoesItem, AcoesOrdem } from "@/features/osr-alterar-status";
import { CronometroItem, useApontamentosOrdem } from "@/features/osr-cronometro";
import { GerarNumeroSerieButton } from "@/features/osr-gerar-numero-serie";
import { AdicionarItensOsr } from "@/features/osr-abrir-ordem";
import { EditarCabecalhoOsr, EditarItemPendente, RemoverItemButton } from "@/features/osr-editar-ordem";
import { CancelarOsrDialog } from "@/features/osr-cancelar-ordem";
import { PdfOsrSecao } from "@/features/osr-gerar-pdf";
import { AnexosOsrSecao } from "@/features/osr-anexos";
import { ImprimirEtiquetaButton } from "@/features/osr-etiqueta";
import { VincularOstOrdem } from "@/features/osr-vincular-ost";
import { CondenarTriagemDialog } from "@/features/osr-condenar-triagem";
import { EncaminharComercialOrdem } from "@/features/osr-encaminhar-comercial";
import { NotificarClienteOrdem } from "@/features/osr-notificar-cliente";
import { InsumosItem } from "./InsumosItem";
import { CustosOrdemRodape } from "./CustosOrdemRodape";
import { RequisicoesInsumoSecao } from "./RequisicoesInsumoSecao";

interface Props {
  ordemId: string;
  onFechar: () => void;
  onVerHistoricoAtivo?: (ativoId: string) => void;
}

/** Painel lateral com os dados da OSR, itens e ações. */
export function OsrDetalhe({ ordemId, onFechar, onVerHistoricoAtivo }: Props) {
  const [modoEdicao, setModoEdicao] = useState<"cabecalho" | "adicionar" | null>(null);
  const [itemEditandoId, setItemEditandoId] = useState<string | null>(null);

  const { data: ordem, isLoading, error } = useQuery({
    queryKey: ["osr", "detalhe", ordemId],
    queryFn: () => buscarOrdemDetalhe(ordemId),
  });

  const ativoIds = ordem?.itens.map((i) => i.ativo_id) ?? [];
  const { data: reincidencia } = useQuery({
    queryKey: ["osr", "reincidencia", ativoIds],
    queryFn: () => buscarReincidencia(ativoIds),
    enabled: ativoIds.length > 0,
  });

  // Cronômetro (tempo real), custos de insumos e fichas técnicas (prévia de estoque)
  const { porItem: apontamentosPorItem } = useApontamentosOrdem(ordemId);
  const { data: custosItens } = useQuery({
    queryKey: ["osr", "custos", "itens", ordemId],
    queryFn: () => listarCustosItens(ordemId),
    enabled: !!ordem,
  });
  const produtoIds = (ordem?.itens ?? []).map((i) => i.ativo?.produto_id ?? "").filter(Boolean);
  const { data: fichasPorOrigem } = useQuery({
    queryKey: ["osr", "fichas", "porOrigem", produtoIds],
    queryFn: () => listarFichasAtivasPorOrigem(produtoIds),
    enabled: produtoIds.length > 0,
  });
  // Peças/insumos lançados (osr_itens_insumos), agrupados por item
  const { data: insumosOrdem } = useQuery({
    queryKey: ["osr", "insumos", ordemId],
    queryFn: () => listarInsumosDaOrdem(ordemId),
    enabled: !!ordem,
  });
  const insumosPorItem: Record<string, OsrItemInsumo[]> = {};
  for (const c of insumosOrdem ?? []) (insumosPorItem[c.item_id] ??= []).push(c);

  useEffect(() => {
    // Esc fecha o painel só quando nenhum modal/diálogo está aberto por cima
    const esc = (e: KeyboardEvent) =>
      e.key === "Escape" && !document.querySelector('[role="dialog"], [role="alertdialog"]') && onFechar();
    window.addEventListener("keydown", esc);
    return () => window.removeEventListener("keydown", esc);
  }, [onFechar]);

  const podeVerCustos = usePodeVerCustosOsr();
  const editavel = !!ordem && ordemAberta(ordem.status);

  return (
    <div className="fixed inset-0 z-[9000] flex justify-end bg-slate-900/40 backdrop-blur-sm" onClick={onFechar}>
      <div
        className="w-full max-w-3xl h-full bg-slate-50 shadow-2xl flex flex-col animate-in slide-in-from-right duration-200"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="p-3 sm:p-4 bg-white border-b space-y-3">
          <div className="flex items-center justify-between gap-3">
            <div className="flex items-center gap-2 sm:gap-3 flex-wrap">
              <h2 className="text-lg font-black text-slate-800 font-mono">
                {ordem ? formatarNumeroOsr(ordem.numero_osr) : "OSR"}
              </h2>
              {ordem && <OsrStatusBadge status={ordem.status} />}
            </div>
            <Button variant="ghost" size="icon" onClick={onFechar} className="shrink-0">
              <X className="w-5 h-5" />
            </Button>
          </div>
          {ordem && editavel && (
            <div className="flex flex-wrap items-center gap-2">
              <AcoesOrdem ordem={ordem} />
              <Button
                variant="outline"
                onClick={() => setModoEdicao((m) => (m === "cabecalho" ? null : "cabecalho"))}
                className={`gap-2 ${modoEdicao === "cabecalho" ? "border-indigo-300 text-indigo-700" : ""}`}
              >
                <Pencil className="w-4 h-4" /> Editar
              </Button>
              <CancelarOsrDialog ordem={ordem} />
            </div>
          )}
        </div>

        <div className="flex-1 overflow-y-auto p-3 sm:p-4 space-y-4">
          {isLoading && <Loader2 className="w-6 h-6 animate-spin mx-auto mt-10 text-slate-400" />}
          {error && <p className="text-sm text-red-600">Erro ao carregar a OSR: {(error as Error).message}</p>}

          {ordem && (
            <>
              {ordem.status === "Cancelada" && (
                <div className="bg-red-50 border border-red-200 rounded-xl p-3 sm:p-4 text-sm text-red-800 space-y-1">
                  <p className="font-bold flex items-center gap-2">
                    <Ban className="w-4 h-4" /> OSR cancelada
                    {ordem.cancelado_em && ` em ${formatarDataHora(ordem.cancelado_em)}`}
                  </p>
                  <p>
                    <strong>Motivo:</strong> {ordem.motivo_cancelamento || "—"}
                  </p>
                  {ordem.cancelado_por && <p className="text-xs text-red-700">Por {ordem.cancelado_por}</p>}
                </div>
              )}

              {modoEdicao === "cabecalho" && editavel ? (
                <EditarCabecalhoOsr ordem={ordem} onFechar={() => setModoEdicao(null)} />
              ) : (
              <div className="bg-white rounded-xl border p-4 grid grid-cols-1 md:grid-cols-2 gap-3 text-sm">
                <p className="flex items-center gap-2">
                  <Building2 className="w-4 h-4 text-slate-400" />
                  {ordem.cliente ? (
                    <span>
                      <span className="font-mono font-bold mr-1">
                        {String(ordem.cliente.codigo_sequencial ?? 0).padStart(4, "0")}
                      </span>
                      {ordem.cliente.nome_fantasia || ordem.cliente.razao_social}
                    </span>
                  ) : (
                    <span className="text-slate-500">Estoque próprio (0000)</span>
                  )}
                </p>
                <p className="flex items-center gap-2">
                  <HardHat className="w-4 h-4 text-slate-400" />
                  {ordem.tecnico ? (
                    <span>
                      <span className="font-mono font-bold mr-1">{ordem.tecnico.sigla_tecnico ?? "??"}</span>
                      {ordem.tecnico.nome}
                    </span>
                  ) : (
                    <span className="text-amber-600">Sem técnico</span>
                  )}
                </p>
                <p className="flex items-center gap-2 text-slate-600">
                  <Clock className="w-4 h-4 text-slate-400" />
                  Aberta {formatarDataHora(ordem.data_abertura)}
                  {ordem.data_conclusao && ` · Concluída ${formatarData(ordem.data_conclusao)}`}
                </p>
                {ordem.requisicao && (
                  <p className="flex items-center gap-2 text-indigo-700">
                    <ClipboardList className="w-4 h-4" />
                    Requisição: {ordem.requisicao.produto_texto} (x{ordem.requisicao.quantidade}) ·{" "}
                    {ordem.requisicao.colaborador_nome}
                  </p>
                )}
                <div className="md:col-span-2">
                  <VincularOstOrdem ordem={ordem} />
                </div>
                <div className="md:col-span-2 empty:hidden">
                  <EncaminharComercialOrdem ordem={ordem} podeVerCustos={podeVerCustos} />
                </div>
                <div className="md:col-span-2 empty:hidden">
                  <NotificarClienteOrdem ordem={ordem} />
                </div>
                {ordem.observacoes && (
                  <p className="md:col-span-2 text-slate-600 italic border-t pt-2">{ordem.observacoes}</p>
                )}
              </div>
              )}

              <div className="space-y-3">
                {ordem.itens.map((item, idx) => (
                  <div key={item.id} className="bg-white rounded-xl border p-4 space-y-3">
                    <div className="flex flex-wrap items-start justify-between gap-2">
                      <div className="space-y-1">
                        <p className="text-[10px] font-black uppercase text-slate-400">Item {idx + 1}</p>
                        <p className="font-bold text-slate-800 flex flex-wrap items-center gap-2">
                          {descricaoAtivo(item.ativo)}
                          {item.ativo && <TipoItemBadge tipo={item.ativo.tipo_item} />}
                          {item.ativo && <PropriedadeCarcacaBadge propriedade={item.ativo.propriedade_carcaca} />}
                        </p>
                        <div className="flex flex-wrap items-center gap-2">
                          <NumeroSerieTag numero={item.ativo?.numero_serie} />
                          {item.ativo && (
                            <span className="text-[11px] text-slate-500">
                              Carcaça {ORIGEM_CARCACA_LABEL[item.ativo.origem_carcaca]}
                              {item.ativo.numero_serie_original && ` · Orig. ${item.ativo.numero_serie_original}`}
                            </span>
                          )}
                          {item.primeiro_recondicionamento && (
                            <span className="text-[11px] text-slate-500">
                              1º recond.: <strong>{item.primeiro_recondicionamento}</strong>
                            </span>
                          )}
                          <ReincidenciaBadge dados={reincidencia?.[item.ativo_id]} />
                          {item.ativo && <SemCondicoesBadge ativo={item.ativo} />}
                        </div>
                      </div>
                      <OsrItemStatusBadge status={item.status} />
                    </div>

                    {(item.defeito || item.defeito_relatado) && (
                      <p className="text-xs text-slate-600">
                        <strong>Defeito:</strong> {item.defeito?.descricao}
                        {item.defeito && item.defeito_relatado && " — "}
                        {item.defeito_relatado}
                      </p>
                    )}

                    {item.status === "Concluído" && (
                      <div className="text-xs bg-emerald-50 border border-emerald-100 rounded-lg p-2 space-y-1">
                        <p>
                          <strong>Serviço:</strong> {item.servico_executado}
                        </p>
                        {item.laudo && (
                          <p>
                            <strong>Laudo:</strong> {item.laudo}
                          </p>
                        )}
                        <p className="text-emerald-800">
                          {item.tempo_gasto_min} min
                          {podeVerCustos && (
                            <>
                              {" "}
                              · Insumos {formatarMoeda(custosItens?.[item.id]?.custo_insumos ?? item.custo_insumos)} + Mão
                              de obra {formatarMoeda(custosItens?.[item.id]?.custo_mao_obra ?? item.custo_mao_obra)} ={" "}
                              <strong>
                                Custo real{" "}
                                {formatarMoeda(
                                  custosItens?.[item.id]?.custo_real ??
                                    Number(item.custo_insumos ?? 0) + Number(item.custo_mao_obra ?? 0),
                                )}
                              </strong>
                              <span className="text-slate-500">
                                {" "}
                                · Oportunidade (à parte){" "}
                                {formatarMoeda(custosItens?.[item.id]?.custo_oportunidade ?? item.custo_oportunidade)}
                              </span>
                            </>
                          )}
                        </p>
                        {item.estoque_movimentado_em && (
                          <p className="text-emerald-700">
                            Estoque movimentado em {formatarDataHora(item.estoque_movimentado_em)}: baixa da carcaça e
                            entrada do produto final.
                          </p>
                        )}
                      </div>
                    )}

                    {item.status === "Descartado" && (
                      <div className="text-xs bg-red-50 border border-red-100 rounded-lg p-2 text-red-700 space-y-1">
                        <p>
                          <strong>{item.condenado_triagem ? "Condenado na triagem:" : "Descartado para reciclagem:"}</strong>{" "}
                          {item.ativo?.motivo_descarte || "—"}
                        </p>
                        {item.condenado_triagem && (
                          <p className="text-red-600">Sem cobrança de mão de obra · laudo fotográfico nos anexos do item.</p>
                        )}
                        {item.tempo_gasto_min != null && (
                          <p>
                            {item.tempo_gasto_min} min
                            {podeVerCustos &&
                              ` · Mão de obra ${formatarMoeda(item.custo_mao_obra)} · Oportunidade (à parte) ${formatarMoeda(
                                item.custo_oportunidade,
                              )}`}
                          </p>
                        )}
                      </div>
                    )}

                    {item.status === "Concluído" && item.ativo?.sem_condicoes_novo_recond && (
                      <p className="text-xs bg-orange-50 border border-orange-200 rounded-lg p-2 text-orange-800">
                        <strong>Sem condições para novos recondicionamentos:</strong> {item.ativo.motivo_sem_condicoes}
                      </p>
                    )}

                    <CronometroItem item={item} apontamentos={apontamentosPorItem[item.id]} editavel={editavel} />

                    <InsumosItem
                      item={item}
                      consumos={insumosPorItem[item.id] ?? []}
                      sugestoes={item.ativo?.produto_id ? fichasPorOrigem?.[item.ativo.produto_id]?.insumos : undefined}
                      editavel={editavel}
                    />

                    {editavel && itemEditandoId === item.id && item.status === "Pendente" && (
                      <EditarItemPendente
                        item={item}
                        reincidente={(reincidencia?.[item.ativo_id]?.total_osr ?? 1) > 1}
                        onFechar={() => setItemEditandoId(null)}
                      />
                    )}

                    <div className="flex flex-wrap items-center gap-2">
                      {editavel && item.ativo && !item.ativo.numero_serie && item.ativo.status !== "Descartado" && (
                        <GerarNumeroSerieButton ativoId={item.ativo.id} tecnico={ordem.tecnico} />
                      )}
                      {editavel && (
                        <AcoesItem
                          ordem={ordem}
                          item={item}
                          apontamentos={apontamentosPorItem[item.id]}
                          ficha={item.ativo?.produto_id ? fichasPorOrigem?.[item.ativo.produto_id] ?? null : null}
                          custoInsumos={custosItens?.[item.id]?.custo_insumos ?? 0}
                        />
                      )}
                      {editavel && <CondenarTriagemDialog ordem={ordem} item={item} />}
                      {editavel && item.status === "Pendente" && itemEditandoId !== item.id && (
                        <Button
                          size="sm"
                          variant="ghost"
                          onClick={() => setItemEditandoId(item.id)}
                          className="h-7 text-[11px] gap-1 text-indigo-700 hover:bg-indigo-50"
                        >
                          <Pencil className="w-3 h-3" /> Editar item
                        </Button>
                      )}
                      {editavel && item.status === "Pendente" && ordem.itens.length > 1 && (
                        <RemoverItemButton item={item} />
                      )}
                      {item.ativo && <ImprimirEtiquetaButton ativo={item.ativo} />}
                      {item.ativo?.numero_serie?.trim() && (
                        <Button asChild size="sm" variant="ghost" className="h-7 text-[11px] text-indigo-700">
                          <Link to={caminhoFichaAtivo(item.ativo.numero_serie)}>Abrir ficha</Link>
                        </Button>
                      )}
                      {onVerHistoricoAtivo && (
                        <Button
                          size="sm"
                          variant="ghost"
                          className="h-7 text-[11px] text-slate-500"
                          onClick={() => onVerHistoricoAtivo(item.ativo_id)}
                        >
                          Ver histórico do ativo
                        </Button>
                      )}
                    </div>
                  </div>
                ))}
              </div>

              <RequisicoesInsumoSecao ordem={ordem} editavel={editavel} />

              <AnexosOsrSecao ordem={ordem} editavel={editavel} />

              <PdfOsrSecao ordem={ordem} podeVerCustos={podeVerCustos} />

              {editavel &&
                (modoEdicao === "adicionar" ? (
                  <AdicionarItensOsr ordem={ordem} onConcluido={() => setModoEdicao(null)} onCancelar={() => setModoEdicao(null)} />
                ) : (
                  <Button
                    variant="outline"
                    onClick={() => setModoEdicao("adicionar")}
                    className="w-full gap-2 border-dashed text-emerald-700 border-emerald-300 hover:bg-emerald-50"
                  >
                    <Plus className="w-4 h-4" /> Adicionar itens
                  </Button>
                ))}
            </>
          )}
        </div>

        {ordem && <CustosOrdemRodape ordemId={ordemId} podeVerCustos={podeVerCustos} />}
      </div>
    </div>
  );
}
