import { useQuery } from "@tanstack/react-query";
import { Activity, ChevronLeft, ChevronRight, FileText, Loader2, MapPin, Search, UserRound } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarDataHora } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { buscarMovimentacoesProduto, listarSaldosProduto } from "../api/estoqueApi";
import { rotuloOrigemMovimentacao, rotuloTipoMovimentacao } from "../model/types";

interface Props {
  produto: { id: string; sku: string | null; nome: string } | null;
  onFechar: () => void;
}

const fmt = (v: number | null | undefined) => Number(v ?? 0).toLocaleString("pt-BR", { maximumFractionDigits: 3 });

/** Saldo por local e extrato do ledger do produto (15 por página, busca no servidor). */
export function ExtratoProdutoDialog({ produto, onFechar }: Props) {
  const aberto = produto !== null;
  const saldos = useQuery({
    queryKey: ["estoque", "saldos", produto?.id],
    queryFn: () => listarSaldosProduto(produto!.id),
    enabled: aberto,
  });
  const extrato = usePaginatedSearch({
    queryKey: ["estoque", "extrato", produto?.id],
    fetcher: buscarMovimentacoesProduto(produto?.id ?? ""),
    enabled: aberto,
  });
  // Saldo negativo (venda/OST antes da NF) também aparece, em vermelho
  const comSaldo = (saldos.data ?? []).filter((s) => s.quantidade_disponivel !== 0 || s.quantidade_reservada > 0);

  const fechar = () => {
    extrato.limpar();
    onFechar();
  };

  return (
    <Dialog open={aberto} onOpenChange={(o) => !o && fechar()}>
      <DialogContent className="max-w-4xl max-h-[90vh] flex flex-col overflow-hidden p-0 gap-0">
        <DialogHeader className="p-5 border-b border-slate-100 bg-indigo-50 text-left">
          <DialogTitle className="flex items-center gap-2 text-indigo-900">
            <FileText className="w-5 h-5 text-indigo-600" /> Extrato do produto
          </DialogTitle>
          <DialogDescription className="text-indigo-700 font-semibold truncate">
            {produto?.sku ? `${produto.sku} · ` : ""}
            {produto?.nome}
          </DialogDescription>
        </DialogHeader>

        <div className="flex-1 overflow-y-auto p-5 space-y-6">
          <section className="space-y-3">
            <h3 className="text-xs font-bold text-slate-400 uppercase tracking-widest flex items-center gap-2">
              <MapPin className="w-4 h-4" /> Saldo por local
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
                    className="bg-white border border-slate-200 shadow-sm rounded-lg px-4 py-3 flex flex-col items-center min-w-[120px]"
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
                    {s.quantidade_reservada > 0 && (
                      <span className="text-[10px] text-amber-700 mt-0.5">{fmt(s.quantidade_reservada)} reservado</span>
                    )}
                  </div>
                ))
              )}
            </div>
          </section>

          <section className="space-y-3 pt-5 border-t border-slate-100">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h3 className="text-xs font-bold text-slate-400 uppercase tracking-widest flex items-center gap-2">
                <Activity className="w-4 h-4" /> Movimentações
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
                        <tr key={mov.id} className="hover:bg-slate-50">
                          <td className="p-3">
                            <p className="font-semibold text-slate-800 whitespace-nowrap">{formatarDataHora(mov.data_movimentacao)}</p>
                            <p className="text-[10px] text-slate-500 flex items-center gap-1 mt-0.5">
                              <UserRound className="w-3 h-3" /> {mov.usuario_nome || "Sistema"}
                            </p>
                          </td>
                          <td className="p-3">
                            <p className="font-semibold text-slate-700">
                              {mov.fornecedor_cliente || rotuloOrigemMovimentacao(mov.origem_modulo)}
                            </p>
                            <p className="text-[10px] text-slate-500 mt-0.5 bg-slate-100 inline-block px-1.5 rounded">
                              {rotuloOrigemMovimentacao(mov.origem_modulo)} · C.C.: {mov.centro_custo || "Geral"}
                            </p>
                            {mov.observacao && <p className="text-[11px] text-slate-500 mt-1 max-w-xs">{mov.observacao}</p>}
                          </td>
                          <td className="p-3">
                            <span className="text-xs font-mono font-bold text-indigo-600 bg-indigo-50 px-2 py-0.5 rounded border border-indigo-100">
                              {mov.documento || "Sem ref."}
                            </span>
                            {mov.documento_ref && mov.documento_ref !== mov.documento && (
                              <p className="text-[10px] text-slate-500 mt-1">Ref.: {mov.documento_ref}</p>
                            )}
                            <p className="text-[10px] text-slate-500 mt-1">{mov.local?.nome ?? "Sem local"}</p>
                          </td>
                          <td className="p-3 text-right">
                            <p className={`font-black text-base ${entrada ? "text-emerald-600" : "text-rose-600"}`}>
                              {entrada ? "+" : "−"}
                              {fmt(mov.quantidade)}
                            </p>
                            <p className="text-[9px] font-bold text-slate-400 uppercase">
                              {rotuloTipoMovimentacao(mov.tipo)}
                              {mov.saldo_local_posterior != null && (
                                <>
                                  {" · saldo "}
                                  <span className={mov.saldo_local_posterior < 0 ? "text-red-600" : undefined}>
                                    {fmt(mov.saldo_local_posterior)}
                                  </span>
                                </>
                              )}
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
                <Button variant="outline" size="sm" onClick={extrato.paginaAnterior} disabled={extrato.pagina === 0 || extrato.carregando}>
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
          </section>
        </div>
      </DialogContent>
    </Dialog>
  );
}
