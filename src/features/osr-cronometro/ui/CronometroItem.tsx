import { useState } from "react";
import { ChevronDown, ChevronUp, Loader2, Pause, Play, Timer } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { formatarDataHora } from "@/shared/lib/format";
import { formatarDuracao, useSegundosApontados, type OsrApontamento, type OsrItem } from "@/entities/osr";
import { useCronometroMutations } from "../model/useCronometro";

interface Props {
  item: Pick<OsrItem, "id" | "status">;
  apontamentos: OsrApontamento[] | undefined;
  /** OSR aberta (Pendente / Em Andamento): habilita iniciar e pausar. */
  editavel: boolean;
}

/**
 * Cronômetro do item no relógio do servidor (consistente entre PC e celular).
 * Iniciar em item Pendente coloca o item (e a OSR) em andamento.
 */
export function CronometroItem({ item, apontamentos, editavel }: Props) {
  const { segundos, aberto, total } = useSegundosApontados(apontamentos);
  const { iniciar, pausar } = useCronometroMutations();
  const [pausando, setPausando] = useState(false);
  const [observacao, setObservacao] = useState("");
  const [verSegmentos, setVerSegmentos] = useState(false);

  const itemAtivo = item.status === "Pendente" || item.status === "Em Andamento";
  const podeControlar = editavel && itemAtivo;
  if (!podeControlar && total === 0) return null;

  const ocupado = iniciar.isPending || pausar.isPending;

  const confirmarPausa = () => {
    if (!aberto) return;
    pausar.mutate(
      { apontamentoId: aberto.id, observacao },
      {
        onSuccess: () => {
          setPausando(false);
          setObservacao("");
        },
      },
    );
  };

  return (
    <div
      className={`rounded-lg border p-2 space-y-2 ${
        aberto ? "bg-blue-50/70 border-blue-200" : "bg-slate-50 border-slate-200"
      }`}
    >
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Timer className={`w-4 h-4 ${aberto ? "text-blue-600 animate-pulse" : "text-slate-400"}`} />
          <span className={`font-mono font-black text-base ${aberto ? "text-blue-700" : "text-slate-700"}`}>
            {formatarDuracao(segundos)}
          </span>
          <span className="text-[11px] text-slate-500">
            {aberto
              ? `rodando · ${aberto.tecnico?.sigla_tecnico ?? aberto.tecnico?.nome ?? "técnico"}`
              : total > 0
                ? `${total} segmento(s)`
                : "cronômetro parado"}
          </span>
        </div>

        <div className="flex items-center gap-1">
          {total > 0 && (
            <Button
              size="sm"
              variant="ghost"
              onClick={() => setVerSegmentos((v) => !v)}
              className="h-7 text-[11px] gap-1 text-slate-500"
            >
              {verSegmentos ? <ChevronUp className="w-3 h-3" /> : <ChevronDown className="w-3 h-3" />} Segmentos
            </Button>
          )}
          {podeControlar && !aberto && (
            <Button
              size="sm"
              onClick={() => iniciar.mutate(item.id)}
              disabled={ocupado}
              className="h-7 text-[11px] gap-1 bg-blue-600 hover:bg-blue-700 text-white"
            >
              {iniciar.isPending ? <Loader2 className="w-3 h-3 animate-spin" /> : <Play className="w-3 h-3" />}
              {total > 0 ? "Retomar" : "Iniciar cronômetro"}
            </Button>
          )}
          {podeControlar && aberto && !pausando && (
            <Button
              size="sm"
              variant="outline"
              onClick={() => setPausando(true)}
              disabled={ocupado}
              className="h-7 text-[11px] gap-1 border-blue-300 text-blue-700 hover:bg-blue-100"
            >
              <Pause className="w-3 h-3" /> Pausar
            </Button>
          )}
        </div>
      </div>

      {pausando && aberto && (
        <div className="flex flex-col sm:flex-row gap-2">
          <Input
            value={observacao}
            onChange={(e) => setObservacao(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && confirmarPausa()}
            placeholder="Justificativa da pausa (ex.: aguardando peça, almoço)"
            className="bg-white h-8 text-sm"
            autoFocus
          />
          <div className="flex gap-2 shrink-0">
            <Button size="sm" variant="outline" onClick={() => setPausando(false)} disabled={pausar.isPending}>
              Voltar
            </Button>
            <Button
              size="sm"
              onClick={confirmarPausa}
              disabled={pausar.isPending}
              className="gap-1 bg-blue-600 hover:bg-blue-700 text-white"
            >
              {pausar.isPending ? <Loader2 className="w-3 h-3 animate-spin" /> : <Pause className="w-3 h-3" />}
              Confirmar pausa
            </Button>
          </div>
        </div>
      )}

      {verSegmentos && total > 0 && (
        <ul className="divide-y divide-slate-200 text-[11px] text-slate-600 bg-white rounded-md border">
          {(apontamentos ?? []).map((a) => (
            <li key={a.id} className="px-2 py-1.5 flex flex-wrap items-center justify-between gap-x-3 gap-y-0.5">
              <span>
                <strong className="font-mono">{a.tecnico?.sigla_tecnico ?? "--"}</strong> {formatarDataHora(a.iniciado_em)}
                {" → "}
                {a.pausado_em ? formatarDataHora(a.pausado_em) : <span className="text-blue-700 font-bold">em curso</span>}
              </span>
              <span className="font-mono font-bold">
                {a.pausado_em ? formatarDuracao(a.duracao_segundos ?? 0) : "—"}
              </span>
              {a.observacao_tempo && <span className="w-full italic text-slate-500">{a.observacao_tempo}</span>}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
