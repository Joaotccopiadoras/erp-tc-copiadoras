import { useState } from "react";
import { CheckCircle2, PlayCircle, Recycle, XCircle } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import { formatarMoeda } from "@/shared/lib/format";
import type { OsrItem, OsrOrdemDetalhe } from "@/entities/osr";
import type { ResultadoFinalizacao } from "../api/finalizarItem";
import { calcularCustosItem, minutosDesde } from "../model/custos";
import { useAlterarStatusOsr } from "../model/useAlterarStatusOsr";

interface Props {
  ordem: OsrOrdemDetalhe;
  item: OsrItem;
}

/**
 * Pendente → "Iniciar item".
 * Em Andamento → finalização: "Deu certo" (com opção de marcar a carcaça sem condições
 * para novos recondicionamentos) ou "Não deu certo" (descartado para reciclagem).
 */
export function AcoesItem({ ordem, item }: Props) {
  const { iniciarItem, finalizar } = useAlterarStatusOsr();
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

  const tempoNum = parseInt(tempo, 10) || 0;
  const custos = calcularCustosItem(tempoNum, ordem.tecnico?.valor_hora, ordem.tecnico?.valor_hora_oportunidade);
  const falha = resultado === "FALHA";
  const pedeMotivo = falha || semCondicoes;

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
          <label className="text-[11px] font-bold uppercase text-slate-700">Tempo gasto (min) *</label>
          <Input type="number" min={1} value={tempo} onChange={(e) => setTempo(e.target.value)} className="bg-white h-8" />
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

      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="text-[11px] text-slate-700">
          Mão de obra: <strong>{formatarMoeda(custos.custo_mao_obra)}</strong> · Oportunidade:{" "}
          <strong>{formatarMoeda(custos.custo_oportunidade)}</strong>
        </p>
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
