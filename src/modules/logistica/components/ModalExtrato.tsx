import { useQuery } from "@tanstack/react-query";
import { FileText, MapPin, X, Activity, Database, Loader2, Search, ChevronLeft, ChevronRight } from "lucide-react";
import { Input } from "@/shared/components/ui/input";
import { Button } from "@/shared/components/ui/button";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  buscarMovimentacoesProduto,
  listarSaldosProduto,
  rotuloOrigemMovimentacao,
  rotuloTipoMovimentacao,
} from "@/entities/estoque";

interface ModalExtratoProps {
  produto: { id: string; sku: string | null; nome: string };
  onClose: () => void;
}

const fmt = (v: number | null | undefined) => Number(v ?? 0).toLocaleString("pt-BR", { maximumFractionDigits: 3 });

/** Ficha do produto: saldo por local e extrato do ledger (15 por página, busca no servidor). */
export default function ModalExtrato({ produto, onClose }: ModalExtratoProps) {
  const saldos = useQuery({
    queryKey: ["estoque", "saldos", produto.id],
    queryFn: () => listarSaldosProduto(produto.id),
  });
  const extrato = usePaginatedSearch({
    queryKey: ["estoque", "extrato", produto.id],
    fetcher: buscarMovimentacoesProduto(produto.id),
  });
  // Saldo negativo (venda/OST antes da NF) também aparece, em vermelho
  const comSaldo = (saldos.data ?? []).filter((s) => s.quantidade_disponivel !== 0 || s.quantidade_reservada > 0);

  return (
    <div className="fixed inset-0 z-[10000] flex items-center justify-center bg-slate-900/60 backdrop-blur-sm p-4 animate-in fade-in">
      <div className="bg-white rounded-2xl border border-slate-200 shadow-lg w-full max-w-4xl overflow-hidden flex flex-col h-[90vh]">
        <div className="p-5 border-b border-slate-100 flex justify-between items-center bg-indigo-50 shrink-0">
          <div>
            <h2 className="text-xl font-black text-indigo-900 flex items-center gap-2">
              <FileText className="w-5 h-5 text-indigo-600" /> Ficha do Produto
            </h2>
            <p className="text-xs text-indigo-700 font-bold mt-1 uppercase tracking-widest">
              {produto.sku} - {produto.nome}
            </p>
          </div>
          <button onClick={onClose} className="p-2 text-indigo-600 hover:bg-indigo-100 rounded-full" aria-label="Fechar">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="flex-1 overflow-y-auto p-6 space-y-6">
          <div className="space-y-3">
            <h3 className="text-xs font-bold text-slate-400 uppercase tracking-widest flex items-center gap-2">
              <MapPin className="w-4 h-4" /> Onde está guardado? (Saldo por local)
            </h3>
            <div className="flex gap-3 flex-wrap">
              {saldos.isLoading ? (
                <Loader2 className="w-5 h-5 animate-spin text-slate-400" />
              ) : saldos.isError ? (
                <p className="text-sm text-red-700">{mensagemErro(saldos.error)}</p>
              ) : comSaldo.length === 0 ? (
                <p className="text-sm text-slate-500 italic bg-slate-50 px-4 py-2 rounded-md border border-slate-200">
                  Sem saldo em nenhum local.
                </p>
              ) : (
                comSaldo.map((s) => (
                  <div
                    key={s.local_id}
                    className="bg-white border border-slate-200 shadow-sm rounded-lg px-4 py-3 flex flex-col items-center justify-center min-w-[120px]"
                  >
                    <span
                      className={`text-2xl font-black ${s.quantidade_disponivel < 0 ? "text-red-600" : "text-emerald-600"}`}
                      title={s.quantidade_disponivel < 0 ? "Saldo negativo: aguardando a NF de entrada" : undefined}
                    >
                      {fmt(s.quantidade_disponivel)}
                    </span>
                    <span className="text-[10px] font-bold text-slate-500 uppercase mt-1 text-center leading-tight">
                      {s.local_nome}
                      {!s.ativo && " (inativo)"}
                    </span>
                  </div>
                ))
              )}
            </div>
          </div>

          <div className="space-y-3 pt-6 border-t border-slate-100">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h3 className="text-xs font-bold text-slate-400 uppercase tracking-widest flex items-center gap-2">
                <Activity className="w-4 h-4" /> Extrato de Movimentações (Auditoria)
              </h3>
              <div className="relative w-full sm:w-72">
                <Search className="w-4 h-4 absolute left-2.5 top-2.5 text-slate-400" />
                <Input
                  value={extrato.termo}
                  onChange={(e) => extrato.setTermo(e.target.value)}
                  placeholder="Documento, referência ou origem"
                  className="pl-8 h-9"
                />
              </div>
            </div>

            <div className="border border-slate-200 rounded-lg overflow-x-auto">
              <table className="w-full text-left border-collapse text-sm">
                <thead>
                  <tr className="bg-slate-100 text-slate-600 text-[10px] uppercase tracking-wider">
                    <th className="p-3 font-semibold border-b">Data / Responsável</th>
                    <th className="p-3 font-semibold border-b">Natureza / Origem</th>
                    <th className="p-3 font-semibold border-b">Documento / Local</th>
                    <th className="p-3 font-semibold border-b text-right">Movimentação</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {extrato.erro ? (
                    <tr>
                      <td colSpan={4} className="p-6 text-center text-red-700">
                        {mensagemErro(extrato.erro)}
                      </td>
                    </tr>
                  ) : extrato.carregando && extrato.rows.length === 0 ? (
                    <tr>
                      <td colSpan={4} className="p-8 text-center text-slate-400">
                        <Loader2 className="w-6 h-6 animate-spin mx-auto" />
                      </td>
                    </tr>
                  ) : extrato.rows.length === 0 ? (
                    <tr>
                      <td colSpan={4} className="p-8 text-center text-slate-400 italic">
                        Nenhuma movimentação registrada.
                      </td>
                    </tr>
                  ) : (
                    extrato.rows.map((mov) => {
                      const entrada = mov.sentido > 0;
                      return (
                        <tr key={mov.id} className="hover:bg-slate-50 transition-colors">
                          <td className="p-3">
                            <p className="font-bold text-slate-800">
                              {new Date(mov.data_movimentacao).toLocaleDateString("pt-BR", { hour: "2-digit", minute: "2-digit" })}
                            </p>
                            <p className="text-[10px] text-slate-500 flex items-center gap-1 mt-0.5">
                              <Database className="w-3 h-3" /> {mov.usuario_nome || "Sistema"}
                            </p>
                          </td>
                          <td className="p-3">
                            <p className="font-semibold text-slate-700 text-sm">
                              {mov.fornecedor_cliente || rotuloOrigemMovimentacao(mov.origem_modulo)}
                            </p>
                            <p className="text-[10px] text-slate-500 mt-0.5 bg-slate-100 inline-block px-1.5 rounded">
                              {rotuloOrigemMovimentacao(mov.origem_modulo)} · C.C: {mov.centro_custo || "Geral"}
                            </p>
                          </td>
                          <td className="p-3">
                            <span className="text-xs font-mono font-bold text-indigo-600 bg-indigo-50 px-2 py-0.5 rounded border border-indigo-100">
                              {mov.documento || "Sem Ref"}
                            </span>
                            <p className="text-[10px] text-slate-500 mt-1">{mov.local?.nome ?? "Sem local"}</p>
                          </td>
                          <td className="p-3 text-right">
                            <p className={`font-black text-base ${entrada ? "text-emerald-600" : "text-rose-600"}`}>
                              {entrada ? "+" : "−"}
                              {fmt(mov.quantidade)}
                            </p>
                            <p className="text-[9px] font-bold text-slate-400 uppercase">
                              {rotuloTipoMovimentacao(mov.tipo)}
                              {mov.saldo_local_posterior != null && ` · saldo ${fmt(mov.saldo_local_posterior)}`}
                            </p>
                          </td>
                        </tr>
                      );
                    })
                  )}
                </tbody>
              </table>
            </div>

            <div className="flex items-center justify-between text-xs text-slate-500">
              <span>
                {extrato.total} movimentação(ões) · Página {extrato.pagina + 1} de {extrato.totalPaginas}
              </span>
              <div className="flex gap-2">
                <Button
                  variant="outline"
                  size="sm"
                  onClick={extrato.paginaAnterior}
                  disabled={extrato.pagina === 0 || extrato.carregando}
                >
                  <ChevronLeft className="w-4 h-4" /> Anterior
                </Button>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={extrato.proximaPagina}
                  disabled={extrato.pagina + 1 >= extrato.totalPaginas || extrato.carregando}
                >
                  Próxima <ChevronRight className="w-4 h-4" />
                </Button>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}
