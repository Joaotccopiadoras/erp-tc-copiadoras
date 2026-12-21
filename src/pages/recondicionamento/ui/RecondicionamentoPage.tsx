import { useEffect, useState } from "react";
import { useSearchParams } from "react-router-dom";
import { BarChart3, ClipboardList, FileCog, FlaskConical, History, LayoutDashboard, Plus, Recycle } from "lucide-react";
import AppLayout from "@/shared/components/layout/AppLayout";
import { Button } from "@/shared/components/ui/button";
import type { RequisicaoDemanda } from "@/entities/requisicao";
import { usePodeVerCustosOsr } from "@/entities/osr";
import { AbrirOsrForm } from "@/features/osr-abrir-ordem";
import { OsrPainel } from "@/widgets/osr-painel";
import { OsrGradeFinalizadas } from "@/widgets/osr-grade-finalizadas";
import { DemandasRequisicao } from "@/widgets/osr-demandas-requisicao";
import { OsrDetalhe } from "@/widgets/osr-detalhe-ordem";
import { HistoricoAtivo } from "@/widgets/osr-historico-ativo";
import { FichasTecnicasPainel } from "@/widgets/osr-fichas-tecnicas";
import { BancadaPainel } from "@/widgets/osr-bancada";
import { IndicadoresPainel } from "@/widgets/osr-indicadores";

type Aba = "painel" | "demandas" | "ativos" | "bancada" | "fichas" | "indicadores";

const ABAS: { id: Aba; rotulo: string; icone: typeof LayoutDashboard; cor: string }[] = [
  { id: "painel", rotulo: "Painel de OSR", icone: LayoutDashboard, cor: "text-blue-700" },
  { id: "demandas", rotulo: "Demandas", icone: ClipboardList, cor: "text-indigo-700" },
  { id: "ativos", rotulo: "Ativos & Histórico", icone: History, cor: "text-emerald-700" },
  { id: "bancada", rotulo: "Bancada", icone: FlaskConical, cor: "text-emerald-700" },
  { id: "fichas", rotulo: "Fichas técnicas", icone: FileCog, cor: "text-violet-700" },
  { id: "indicadores", rotulo: "Indicadores", icone: BarChart3, cor: "text-indigo-700" },
];

/** Abas que exigem permissão de ver custos (administrador ou acesso financeiro). */
const ABAS_CUSTOS: Aba[] = ["indicadores"];

export default function RecondicionamentoPage() {
  // Atalhos vindos de outras telas: ?ost=<id> (abrir OSR da OST) e ?osr=<id> (ver uma OSR)
  const [params, setParams] = useSearchParams();
  const [abaEscolhida, setAba] = useState<Aba>("painel");
  const podeVerCustos = usePodeVerCustosOsr();
  const abasVisiveis = ABAS.filter((a) => podeVerCustos || !ABAS_CUSTOS.includes(a.id));
  // Sem a permissão (ou enquanto carrega), uma aba restrita volta ao painel
  const aba: Aba = podeVerCustos || !ABAS_CUSTOS.includes(abaEscolhida) ? abaEscolhida : "painel";
  const [abrindo, setAbrindo] = useState<{ requisicao: RequisicaoDemanda | null; ostId?: string | null } | null>(() =>
    params.get("ost") ? { requisicao: null, ostId: params.get("ost") } : null,
  );
  const [ordemAbertaId, setOrdemAbertaId] = useState<string | null>(() => params.get("osr"));

  // Consome os atalhos (voltar/atualizar não reabre o formulário)
  useEffect(() => {
    if (params.has("ost") || params.has("osr")) setParams({}, { replace: true });
  }, [params, setParams]);
  const [ativoSelecionadoId, setAtivoSelecionadoId] = useState<string | null>(null);
  /** Painel: grade paginada de concluídas/canceladas no lugar do Kanban. */
  const [verFinalizadas, setVerFinalizadas] = useState(false);

  return (
    <AppLayout>
      <div className="space-y-6 max-w-7xl mx-auto mb-12">
        <div className="flex flex-col md:flex-row md:items-end justify-between gap-4 border-b border-slate-200 pb-4">
          <div>
            <h1 className="text-2xl font-bold flex items-center gap-2 text-slate-800">
              <Recycle className="w-6 h-6 text-emerald-600" /> Recondicionamento (OSR)
            </h1>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <div className="flex flex-wrap bg-slate-100 p-1 rounded-lg">
              {abasVisiveis.map((a) => (
                <button
                  key={a.id}
                  onClick={() => {
                    setAba(a.id);
                    setAbrindo(null);
                    setVerFinalizadas(false);
                  }}
                  className={`px-4 py-2 text-sm font-semibold rounded-md transition-colors flex items-center gap-2 ${
                    aba === a.id && !abrindo ? `bg-white shadow-sm ${a.cor}` : "text-slate-600"
                  }`}
                >
                  <a.icone className="w-4 h-4" /> {a.rotulo}
                </button>
              ))}
            </div>
            <Button
              onClick={() => setAbrindo({ requisicao: null })}
              className="bg-emerald-600 hover:bg-emerald-700 text-white gap-2"
            >
              <Plus className="w-4 h-4" /> Nova OSR
            </Button>
          </div>
        </div>

        {abrindo ? (
          <AbrirOsrForm
            // remonta o formulário ao trocar a requisição de origem
            key={abrindo.requisicao?.id ?? abrindo.ostId ?? "manual"}
            requisicao={abrindo.requisicao}
            ostId={abrindo.ostId}
            onCancelar={() => setAbrindo(null)}
            onCriada={(id) => {
              setAbrindo(null);
              setAba("painel");
              setVerFinalizadas(false);
              setOrdemAbertaId(id);
            }}
          />
        ) : aba === "painel" && verFinalizadas ? (
          <OsrGradeFinalizadas onAbrirOrdem={setOrdemAbertaId} onVoltar={() => setVerFinalizadas(false)} />
        ) : aba === "painel" ? (
          <OsrPainel onAbrirOrdem={setOrdemAbertaId} onVisualizarConcluidas={() => setVerFinalizadas(true)} />
        ) : aba === "demandas" ? (
          <DemandasRequisicao onAbrirOsr={(requisicao) => setAbrindo({ requisicao })} />
        ) : aba === "bancada" ? (
          <BancadaPainel />
        ) : aba === "fichas" ? (
          <FichasTecnicasPainel />
        ) : aba === "indicadores" ? (
          <IndicadoresPainel />
        ) : (
          <HistoricoAtivo
            ativoSelecionadoId={ativoSelecionadoId}
            onSelecionarAtivo={setAtivoSelecionadoId}
            onAbrirOrdem={setOrdemAbertaId}
          />
        )}
      </div>

      {ordemAbertaId && (
        <OsrDetalhe
          ordemId={ordemAbertaId}
          onFechar={() => setOrdemAbertaId(null)}
          onVerHistoricoAtivo={(ativoId) => {
            setOrdemAbertaId(null);
            setAbrindo(null);
            setAba("ativos");
            setAtivoSelecionadoId(ativoId);
          }}
        />
      )}
    </AppLayout>
  );
}
