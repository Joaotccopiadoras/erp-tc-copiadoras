import { useQuery } from "@tanstack/react-query";
import { Lock } from "lucide-react";
import { formatarMoeda } from "@/shared/lib/format";
import { buscarCustosOrdem } from "@/entities/osr";

interface Props {
  ordemId: string;
  podeVerCustos: boolean;
}

/**
 * Rodapé do detalhe da OSR com os custos consolidados (vw_osr_custos_ordens):
 * Insumos + Mão de obra = Custo real; Custo de oportunidade em bloco separado.
 */
export function CustosOrdemRodape({ ordemId, podeVerCustos }: Props) {
  const { data: c } = useQuery({
    queryKey: ["osr", "custos", "ordem", ordemId],
    queryFn: () => buscarCustosOrdem(ordemId),
    // Com cronômetro rodando a mão de obra cresce: atualiza a cada minuto
    refetchInterval: (q) => (q.state.data?.cronometro_rodando ? 60_000 : false),
  });

  const tempo = c?.tempo_real_min ?? 0;

  return (
    <div className="p-3 sm:p-4 bg-slate-800 text-white text-xs sm:text-sm space-y-2">
      <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1">
        <span>
          Tempo total: <strong>{tempo} min</strong>
          {c && ` · ${c.total_itens} ${c.total_itens === 1 ? "item" : "itens"}`}
        </span>
        {c?.custo_parcial && podeVerCustos && (
          <span className="text-[11px] text-amber-300">Parcial: itens em andamento estimados pelo cronômetro</span>
        )}
      </div>

      {podeVerCustos ? (
        <div className="grid gap-2 sm:grid-cols-[minmax(0,1fr)_auto]">
          <div className="rounded-lg bg-slate-700/60 px-3 py-2">
            <p className="text-[10px] font-bold uppercase tracking-wide text-slate-300">Custo real</p>
            <p className="flex flex-wrap items-baseline gap-x-1.5">
              <span className="text-slate-300">Insumos</span> {formatarMoeda(c?.custo_insumos ?? 0)}
              <span className="text-slate-400">+</span>
              <span className="text-slate-300">Mão de obra</span> {formatarMoeda(c?.custo_mao_obra ?? 0)}
              <span className="text-slate-400">=</span>
              <strong className="text-emerald-300 text-base">{formatarMoeda(c?.custo_real ?? 0)}</strong>
            </p>
          </div>
          <div className="rounded-lg border border-dashed border-slate-500 px-3 py-2">
            <p className="text-[10px] font-bold uppercase tracking-wide text-slate-300">Custo de oportunidade</p>
            <p>
              <strong className="text-sky-300 text-base">{formatarMoeda(c?.custo_oportunidade ?? 0)}</strong>
              <span className="text-[10px] text-slate-400 ml-1.5">não soma no custo real</span>
            </p>
          </div>
        </div>
      ) : (
        <p className="text-[11px] text-slate-400 flex items-center gap-1">
          <Lock className="w-3 h-3" /> Custos visíveis apenas para administrador ou acesso financeiro.
        </p>
      )}
    </div>
  );
}
