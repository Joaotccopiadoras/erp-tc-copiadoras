import { AlertTriangle, ArrowRight, ClipboardList, Loader2, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData } from "@/shared/lib/format";
import {
  MOTIVO_RECOND_SUPRIMENTO,
  buscarDemandasRecondPaginado,
  dataRequisicao,
  type RequisicaoDemanda,
} from "@/entities/requisicao";

/** Requisições pendentes de "Recondicionamento de Suprimento/Peça" (somente leitura). */
export function DemandasRequisicao({ onAbrirOsr }: { onAbrirOsr: (req: RequisicaoDemanda) => void }) {
  const busca = usePaginatedSearch<RequisicaoDemanda>({
    queryKey: ["osr", "demandas"],
    fetcher: buscarDemandasRecondPaginado,
  });

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
      <div className="p-4 border-b bg-slate-50 flex flex-wrap items-center justify-between gap-3">
        <div>
          <h3 className="font-bold text-slate-700 flex items-center gap-2">
            <ClipboardList className="w-4 h-4 text-indigo-500" /> Demandas vindas de Requisições
          </h3>
          <p className="text-[11px] text-slate-500">
            Requisições pendentes com motivo "{MOTIVO_RECOND_SUPRIMENTO}". Ao abrir a OSR, a requisição sai da fila do
            estoquista.
          </p>
        </div>
        <div className="relative w-72">
          <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="Item, solicitante ou setor..."
            className="pl-9 bg-white"
          />
        </div>
      </div>

      <div className="overflow-x-auto">
        <table className="w-full text-left text-sm border-collapse">
          <thead>
            <tr className="bg-slate-100 text-slate-500 text-[10px] uppercase tracking-wider">
              <th className="p-3">Data</th>
              <th className="p-3">Solicitante / Setor</th>
              <th className="p-3">Suprimento / Peça</th>
              <th className="p-3 text-center">Qtd</th>
              <th className="p-3 text-center">Prioridade</th>
              <th className="p-3 text-right">Ação</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-100">
            {busca.erro ? (
              <tr>
                <td colSpan={6} className="p-6 text-center text-red-600 text-sm">
                  Erro ao carregar: {busca.erro.message}
                </td>
              </tr>
            ) : busca.rows.length === 0 ? (
              <tr>
                <td colSpan={6} className="p-10 text-center text-slate-400">
                  {busca.carregando ? <Loader2 className="w-5 h-5 animate-spin mx-auto" /> : "Nenhuma demanda pendente."}
                </td>
              </tr>
            ) : (
              busca.rows.map((r) => (
                <tr key={r.id} className="hover:bg-slate-50">
                  <td className="p-3 text-slate-600 whitespace-nowrap">{formatarData(dataRequisicao(r))}</td>
                  <td className="p-3">
                    <p className="font-bold text-slate-800">{r.colaborador_nome || "—"}</p>
                    <p className="text-[10px] uppercase text-slate-500">{r.setor_solicitante}</p>
                  </td>
                  <td className="p-3">
                    <p className="font-semibold text-indigo-700">{r.produto?.nome || r.produto_texto}</p>
                    {r.produto?.sku && <p className="text-[10px] font-mono text-slate-400">{r.produto.sku}</p>}
                  </td>
                  <td className="p-3 text-center font-bold">{r.quantidade}</td>
                  <td className="p-3 text-center">
                    <span
                      className={`text-[10px] font-bold uppercase px-2 py-1 rounded-full ${
                        r.prioridade === "Emergência"
                          ? "bg-red-100 text-red-700"
                          : r.prioridade === "Urgente"
                            ? "bg-amber-100 text-amber-700"
                            : "bg-slate-100 text-slate-600"
                      }`}
                    >
                      {r.prioridade === "Emergência" && <AlertTriangle className="w-3 h-3 inline mr-1" />}
                      {r.prioridade || "Normal"}
                    </span>
                  </td>
                  <td className="p-3 text-right">
                    <Button size="sm" onClick={() => onAbrirOsr(r)} className="bg-emerald-600 hover:bg-emerald-700 text-white gap-1">
                      Abrir OSR <ArrowRight className="w-3 h-3" />
                    </Button>
                  </td>
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>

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
  );
}
