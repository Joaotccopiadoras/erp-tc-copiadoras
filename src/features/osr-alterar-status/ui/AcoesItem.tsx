import { useState } from "react";
import { AlertTriangle, ArrowRight, CheckCircle2, PackageCheck, PackageX, PlayCircle, Recycle, Timer, XCircle } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import { formatarMoeda } from "@/shared/lib/format";
import {
  formatarDuracao,
  formatarQuantidade,
  useSegundosApontados,
  type OsrApontamento,
  type OsrFichaDetalhe,
  type OsrItem,
  type OsrOrdemDetalhe,
} from "@/entities/osr";
import type { ResultadoFinalizacao } from "../api/finalizarItem";
import { calcularCustosItem, minutosDesde, minutosDoCronometro } from "../model/custos";
import { previaTransformacao } from "../model/previaEstoque";
import { useAlterarStatusOsr } from "../model/useAlterarStatusOsr";

interface Props {
  ordem: OsrOrdemDetalhe;
  item: OsrItem;
  /** Segmentos do cronômetro do item (tempo real). */
  apontamentos?: OsrApontamento[];
  /** Ficha técnica ativa da carcaça do item (prévia da transformação de estoque). */
  ficha?: OsrFichaDetalhe | null;
  /** Custo dos insumos de bancada já lançados no item. */
  custoInsumos?: number;
}

/**
 * Pendente → "Iniciar item".
 * Em Andamento → finalização: "Deu certo" (com opção de marcar a carcaça sem condições
 * para novos recondicionamentos) ou "Não deu certo" (descartado para reciclagem).
 * Mostra o tempo real (cronômetro), a prévia de custos e a prévia da movimentação de estoque.
 */
export function AcoesItem({ ordem, item, apontamentos, ficha, custoInsumos = 0 }: Props) {
  const { iniciarItem, finalizar } = useAlterarStatusOsr();
  const { segundos, aberto: cronometroAberto, total: qtdApontamentos } = useSegundosApontados(apontamentos);
  const [aberto, setAberto] = useState(false);
  const [resultado, setResultado] = useState<ResultadoFinalizacao>("SUCESSO");
  const [tempo, setTempo] = useState("");
  const [servico, setServico] = useState("");
  const [laudo, setLaudo] = useState(item.laudo ?? "");
  const [semCondicoes, setSemCondicoes] = useState(false);
  const [motivo, setMotivo] = useState("");

  if (ordem.status === "Concluída" || ordem.status === "Cancelada") return null;

  if (item.status === "Pendente") {
    return (
      <Button
        size="sm"
        onClick={() => iniciarItem.mutate({ ordem, item })}
        disabled={iniciarItem.isPending}
        className="h-7 text-[11px] gap-1 bg-blue-600 hover:bg-blue-700 text-white"
      >
        <PlayCircle className="w-3 h-3" /> Iniciar item
      </Button>
    );
  }

  if (item.status !== "Em Andamento") return null;

  if (!aberto) {
    return (
      <Button
        size="sm"
        onClick={() => {
          setTempo(String(minutosDesde(item.data_inicio)));
          setAberto(true);
        }}
        className="h-7 text-[11px] gap-1 bg-emerald-600 hover:bg-emerald-700 text-white"
      >
        <CheckCircle2 className="w-3 h-3" /> Finalizar item
      </Button>
    );
  }

  const peloCronometro = qtdApontamentos > 0;
  const tempoNum = peloCronometro ? minutosDoCronometro(segundos) : parseInt(tempo, 10) || 0;
  const custos = calcularCustosItem(
    tempoNum,
    ordem.tecnico?.valor_hora,
    ordem.tecnico?.valor_hora_oportunidade,
    custoInsumos,
  );
  const falha = resultado === "FALHA";
  const pedeMotivo = falha || semCondicoes;
  const previa = previaTransformacao(item, ficha);

  return (
    <div
      className={`w-full space-y-3 border rounded-lg p-3 ${
        falha ? "bg-red-50/60 border-red-200" : "bg-emerald-50/60 border-emerald-200"
      }`}
    >
      <div className="space-y-1">
        <label className="text-[11px] font-bold uppercase text-slate-700">Resultado do recondicionamento *</label>
        <div className="flex bg-white border rounded-md p-0.5 max-w-md">
          <button
            type="button"
            onClick={() => setResultado("SUCESSO")}
            className={`flex-1 flex items-center justify-center gap-1 text-xs font-bold py-1.5 rounded ${
              !falha ? "bg-emerald-600 text-white" : "text-slate-500"
            }`}
          >
            <CheckCircle2 className="w-3 h-3" /> Deu certo
          </button>
          <button
            type="button"
            onClick={() => setResultado("FALHA")}
            className={`flex-1 flex items-center justify-center gap-1 text-xs font-bold py-1.5 rounded ${
              falha ? "bg-red-600 text-white" : "text-slate-500"
            }`}
          >
            <XCircle className="w-3 h-3" /> Não deu certo
          </button>
        </div>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-4 gap-2">
        <div className="space-y-1">
          <label className="text-[11px] font-bold uppercase text-slate-700">
            {peloCronometro ? "Tempo real (cronômetro)" : "Tempo gasto (min) *"}
          </label>
          {peloCronometro ? (
            <div className="h-8 px-2 flex items-center gap-1.5 bg-white border rounded-md text-sm" title={`${tempoNum} min cobrados`}>
              <Timer className={`w-3.5 h-3.5 ${cronometroAberto ? "text-blue-600 animate-pulse" : "text-slate-400"}`} />
              <span className="font-mono font-bold">{formatarDuracao(segundos)}</span>
              <span className="text-[11px] text-slate-500">≈ {tempoNum} min</span>
            </div>
          ) : (
            <Input type="number" min={1} value={tempo} onChange={(e) => setTempo(e.target.value)} className="bg-white h-8" />
          )}
        </div>
        <div className="space-y-1 md:col-span-3">
          <label className="text-[11px] font-bold uppercase text-slate-700">
            Serviço executado {falha ? "" : "*"}
          </label>
          <Input
            value={servico}
            onChange={(e) => setServico(e.target.value)}
            placeholder={falha ? "O que foi tentado (opcional)" : "Ex.: troca de cilindro e lâmina, recarga 220 g"}
            className="bg-white h-8"
          />
        </div>
      </div>
      {peloCronometro && cronometroAberto && (
        <p className="text-[11px] text-blue-700">O cronômetro em curso será encerrado automaticamente na finalização.</p>
      )}
      {!peloCronometro && (
        <p className="text-[11px] text-slate-500">
          Item sem cronômetro: o tempo informado será usado no custo de mão de obra.
        </p>
      )}

      <div className="space-y-1">
        <label className="text-[11px] font-bold uppercase text-slate-700">Laudo técnico</label>
        <Textarea value={laudo} onChange={(e) => setLaudo(e.target.value)} className="bg-white min-h-[56px] text-sm" />
      </div>

      {!falha && (
        <label className="flex items-start gap-2 text-xs font-semibold text-orange-800 bg-orange-50 border border-orange-200 rounded-md p-2">
          <input
            type="checkbox"
            checked={semCondicoes}
            onChange={(e) => setSemCondicoes(e.target.checked)}
            className="w-4 h-4 mt-0.5 accent-orange-600"
          />
          <span>
            A estrutura/carcaça não suporta novos recondicionamentos
            <span className="block font-normal text-orange-700">
              O item segue disponível, mas não poderá entrar em uma nova OSR.
            </span>
          </span>
        </label>
      )}

      {pedeMotivo && (
        <div className="space-y-1">
          <label className={`text-[11px] font-bold uppercase ${falha ? "text-red-700" : "text-orange-800"}`}>
            {falha ? "Motivo do descarte para reciclagem *" : "Por que não suporta novos recondicionamentos? *"}
          </label>
          <Textarea
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
            placeholder="Ex.: carcaça trincada, desgaste estrutural da engrenagem..."
            className="bg-white min-h-[56px] text-sm"
          />
        </div>
      )}

      {/* Prévia da movimentação de estoque */}
      {falha ? (
        <p className="text-[11px] text-slate-600 bg-white border rounded-md p-2 flex items-center gap-2">
          <PackageX className="w-4 h-4 text-slate-400 shrink-0" /> Descarte: sem movimentação de estoque.
        </p>
      ) : previa.tipo === "TRANSFORMA" ? (
        <div
          className={`text-[11px] bg-white border rounded-md p-2 space-y-1 ${
            previa.semSaldo ? "border-red-300" : "border-emerald-200"
          }`}
        >
          <p className="font-bold uppercase text-slate-600 flex items-center gap-1">
            <PackageCheck className="w-4 h-4 text-emerald-600" /> Movimentação de estoque ao concluir
          </p>
          <p className="flex flex-wrap items-center gap-1 text-slate-700">
            <span className="text-red-700 font-semibold">Baixa 1× {previa.origem}</span>
            {previa.saldoOrigem != null && (
              <span className="text-slate-500">(saldo {formatarQuantidade(previa.saldoOrigem)})</span>
            )}
            <ArrowRight className="w-3 h-3 text-slate-400" />
            <span className="text-emerald-700 font-semibold">Entrada 1× {previa.final}</span>
          </p>
          <p className="text-slate-500">
            Custo da entrada: carcaça + insumos + mão de obra (o custo de oportunidade não entra).
          </p>
          {previa.semSaldo && (
            <p className="text-red-700 font-semibold flex items-start gap-1">
              <AlertTriangle className="w-3.5 h-3.5 mt-0.5 shrink-0" />
              Carcaça sem saldo em estoque: a conclusão será bloqueada. Lance a entrada da carcaça antes de concluir.
            </p>
          )}
        </div>
      ) : (
        <p className="text-[11px] text-slate-600 bg-white border rounded-md p-2 flex items-center gap-2">
          <PackageX className="w-4 h-4 text-slate-400 shrink-0" /> {previa.motivo}
        </p>
      )}

      <div className="flex flex-wrap items-end justify-between gap-2">
        <div className="text-[11px] text-slate-700 space-y-0.5">
          <p>
            Insumos <strong>{formatarMoeda(custos.custo_insumos)}</strong> + Mão de obra{" "}
            <strong>{formatarMoeda(custos.custo_mao_obra)}</strong> = Custo real{" "}
            <strong className="text-slate-900">{formatarMoeda(custos.custo_real)}</strong>
          </p>
          <p className="text-slate-500">
            Oportunidade (à parte): <strong>{formatarMoeda(custos.custo_oportunidade)}</strong>
            {peloCronometro && " · estimativa; o servidor calcula pelo valor/hora de cada apontamento"}
          </p>
        </div>
        <div className="flex gap-2">
          <Button size="sm" variant="outline" onClick={() => setAberto(false)} disabled={finalizar.isPending}>
            Cancelar
          </Button>
          <Button
            size="sm"
            onClick={() =>
              finalizar.mutate(
                {
                  itemId: item.id,
                  resultado,
                  tempoMin: tempoNum,
                  tempoPeloCronometro: peloCronometro,
                  servicoExecutado: servico,
                  laudo,
                  semCondicoes,
                  motivo,
                },
                { onSuccess: () => setAberto(false) },
              )
            }
            disabled={finalizar.isPending}
            className={falha ? "bg-red-600 hover:bg-red-700 text-white gap-1" : "bg-emerald-600 hover:bg-emerald-700 text-white gap-1"}
          >
            {falha ? <Recycle className="w-3 h-3" /> : <CheckCircle2 className="w-3 h-3" />}
            {falha ? "Descartar para reciclagem" : "Confirmar conclusão"}
          </Button>
        </div>
      </div>
    </div>
  );
}
