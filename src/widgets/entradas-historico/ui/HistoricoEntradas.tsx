import { useEffect, useState } from "react";
import { ChevronLeft, ChevronRight, Eye, History, Loader2, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData, formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { buscarDocumentosEntrada, type DocumentoEntradaResumo } from "@/entities/documento-entrada";
import { formatarNumeroPedido } from "@/entities/pedido-compra";
import { DetalheEntradaDialog } from "./DetalheEntradaDialog";

interface Props {
  /** Busca inicial (ex.: ?busca=<nº da NF> vindo do Financeiro). */
  buscaInicial?: string | null;
}

/** NFs lançadas, 15 por página no servidor, com detalhe somente leitura. */
export function HistoricoEntradas({ buscaInicial }: Props) {
  const busca = usePaginatedSearch<DocumentoEntradaResumo>({ queryKey: ["entradas", "historico"], fetcher: buscarDocumentosEntrada });
  const [aberto, setAberto] = useState<DocumentoEntradaResumo | null>(null);
  const { setTermo } = busca;

  useEffect(() => {
    if (buscaInicial) setTermo(buscaInicial);
  }, [buscaInicial, setTermo]);

  const oc = (d: DocumentoEntradaResumo) =>
    d.numero_pedido ? <span className="font-mono text-indigo-700">{formatarNumeroPedido(d.numero_pedido)}</span> : <span className="text-slate-400">Avulsa</span>;

  return (
    <div className="space-y-4">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
        <h2 className="text-lg font-black text-slate-800 flex items-center gap-2">
          <History className="w-5 h-5 text-indigo-600" /> Histórico de entradas
        </h2>
        <div className="relative w-full sm:max-w-md">
          <Search className="w-4 h-4 absolute left-3 top-1/2 -translate-y-1/2 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="Nº da NF, chave, fornecedor ou OC-123"
            className="pl-9 bg-white"
          />
          {busca.carregando && <Loader2 className="w-4 h-4 animate-spin absolute right-3 top-1/2 -translate-y-1/2 text-slate-400" />}
        </div>
      </div>

      {busca.erro ? (
        <p className="p-6 text-center text-red-700 bg-red-50 border border-red-200 rounded-xl">{mensagemErro(busca.erro)}</p>
      ) : busca.carregando && busca.rows.length === 0 ? (
        <div className="p-12 flex justify-center">
          <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
        </div>
      ) : busca.rows.length === 0 ? (
        <p className="p-12 text-center text-slate-400 italic bg-white border border-slate-200 rounded-xl">
          Nenhuma entrada{busca.termo ? " com essa busca" : ""}.
        </p>
      ) : (
        <>
          <div className="hidden md:block bg-white border border-slate-200 rounded-xl overflow-x-auto">
            <table className="w-full text-sm text-left">
              <thead className="bg-slate-50 text-[10px] uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="p-3 font-semibold">Documento</th>
                  <th className="p-3 font-semibold">Fornecedor</th>
                  <th className="p-3 font-semibold">OC</th>
                  <th className="p-3 font-semibold">Local</th>
                  <th className="p-3 font-semibold text-right">Valor</th>
                  <th className="p-3 w-12" />
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {busca.rows.map((d) => (
                  <tr key={d.id} onClick={() => setAberto(d)} className="hover:bg-slate-50 cursor-pointer">
                    <td className="p-3">
                      <p className="font-bold text-slate-800">
                        {d.tipo_documento || "NF"} {d.documento}
                      </p>
                      <p className="text-[11px] text-slate-500">
                        Emissão {formatarData(d.data_emissao)} · lançada {formatarData(d.data_lancamento)}
                      </p>
                    </td>
                    <td className="p-3 max-w-xs">
                      <p className="truncate" title={d.fornecedor_nome}>
                        {d.fornecedor_nome}
                      </p>
                    </td>
                    <td className="p-3 text-xs">{oc(d)}</td>
                    <td className="p-3 text-xs text-slate-600">{d.local_nome ?? "—"}</td>
                    <td className="p-3 text-right font-bold text-emerald-700 whitespace-nowrap">{formatarMoeda(d.valor_total)}</td>
                    <td className="p-3 text-right">
                      <Eye className="w-4 h-4 text-slate-400" />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="md:hidden space-y-2">
            {busca.rows.map((d) => (
              <button
                key={d.id}
                type="button"
                onClick={() => setAberto(d)}
                className="w-full text-left bg-white border border-slate-200 rounded-xl p-3 space-y-1 hover:border-indigo-300"
              >
                <div className="flex items-start justify-between gap-2">
                  <p className="font-bold text-slate-800">
                    {d.tipo_documento || "NF"} {d.documento}
                  </p>
                  <p className="font-bold text-emerald-700">{formatarMoeda(d.valor_total)}</p>
                </div>
                <p className="text-sm text-slate-700 truncate">{d.fornecedor_nome}</p>
                <div className="flex items-center justify-between text-[11px] text-slate-500">
                  <span>{formatarData(d.data_emissao)}</span>
                  {oc(d)}
                </div>
              </button>
            ))}
          </div>
        </>
      )}

      <div className="flex items-center justify-between text-xs text-slate-500">
        <span>
          {busca.total} entrada(s) · Página {busca.pagina + 1} de {busca.totalPaginas}
        </span>
        <div className="flex gap-2">
          <Button variant="outline" size="sm" onClick={busca.paginaAnterior} disabled={busca.pagina === 0 || busca.carregando}>
            <ChevronLeft className="w-4 h-4" /> Anterior
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={busca.proximaPagina}
            disabled={busca.pagina + 1 >= busca.totalPaginas || busca.carregando}
          >
            Próxima <ChevronRight className="w-4 h-4" />
          </Button>
        </div>
      </div>

      <DetalheEntradaDialog documento={aberto} onFechar={() => setAberto(null)} />
    </div>
  );
}
