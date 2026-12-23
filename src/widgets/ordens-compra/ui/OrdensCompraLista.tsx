import { useMemo, useState } from "react";
import { CalendarClock, ChevronLeft, ChevronRight, Loader2, Plus, Search, ShoppingCart, Truck, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData, formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { FornecedorSearchModal, nomeFornecedor } from "@/entities/fornecedor";
import {
  ProgressoRecebimento,
  STATUS_PEDIDO_COMPRA,
  StatusPedidoBadge,
  buscarPedidosCompra,
  formatarNumeroPedido,
  pedidoRecebeNf,
  type FiltrosPedidoCompra,
  type PedidoCompraResumo,
  type StatusPedidoCompra,
} from "@/entities/pedido-compra";

interface Props {
  onNovo: () => void;
  onAbrir: (pedidoId: string) => void;
}

const TODOS = "TODOS";

/** Previsão vencida de pedido que ainda espera mercadoria. */
function atrasado(p: PedidoCompraResumo) {
  if (!p.previsao_entrega || !pedidoRecebeNf(p.status)) return false;
  const hoje = new Date();
  const iso = `${hoje.getFullYear()}-${String(hoje.getMonth() + 1).padStart(2, "0")}-${String(hoje.getDate()).padStart(2, "0")}`;
  return p.previsao_entrega < iso;
}

/** Ordens de compra, 15 por página no servidor, com busca e filtros de status, fornecedor e período. */
export function OrdensCompraLista({ onNovo, onAbrir }: Props) {
  const [status, setStatus] = useState<StatusPedidoCompra | null>(null);
  const [fornecedor, setFornecedor] = useState<{ id: string; nome: string } | null>(null);
  const [de, setDe] = useState("");
  const [ate, setAte] = useState("");
  const [modalFornecedor, setModalFornecedor] = useState(false);

  const filtros = useMemo<FiltrosPedidoCompra>(
    () => ({ status, fornecedorId: fornecedor?.id ?? null, de: de || null, ate: ate || null }),
    [status, fornecedor, de, ate],
  );
  const fetcher = useMemo(() => buscarPedidosCompra(filtros), [filtros]);
  const busca = usePaginatedSearch<PedidoCompraResumo>({ queryKey: ["pedidos-compra", "lista", filtros], fetcher });
  const comFiltro = !!(status || fornecedor || de || ate);

  const aplicar = (fn: () => void) => {
    fn();
    busca.primeiraPagina();
  };
  const limparFiltros = () =>
    aplicar(() => {
      setStatus(null);
      setFornecedor(null);
      setDe("");
      setAte("");
    });

  const previsao = (p: PedidoCompraResumo) =>
    p.previsao_entrega ? (
      <span className={`inline-flex items-center gap-1 ${atrasado(p) ? "text-red-600 font-semibold" : "text-slate-600"}`}>
        <CalendarClock className="w-3.5 h-3.5" /> {formatarData(p.previsao_entrega)}
        {atrasado(p) && <span className="text-[10px] uppercase">atrasado</span>}
      </span>
    ) : (
      <span className="text-slate-400">—</span>
    );

  return (
    <div className="space-y-4">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
        <div>
          <h2 className="text-lg font-black text-slate-800 flex items-center gap-2">
            <ShoppingCart className="w-5 h-5 text-indigo-600" /> Ordens de compra
          </h2>
          <p className="text-sm text-slate-500">Rascunho → enviado → recebido pela entrada de NF.</p>
        </div>
        <Button onClick={onNovo} className="gap-2">
          <Plus className="w-4 h-4" /> Nova ordem
        </Button>
      </div>

      <div className="bg-white border border-slate-200 rounded-xl p-3 space-y-2">
        <div className="relative">
          <Search className="w-4 h-4 absolute left-3 top-1/2 -translate-y-1/2 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="Número (OC-123), fornecedor ou observação"
            className="pl-9 bg-white"
          />
          {busca.carregando && <Loader2 className="w-4 h-4 animate-spin absolute right-3 top-1/2 -translate-y-1/2 text-slate-400" />}
        </div>
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.4fr)_minmax(0,1fr)_minmax(0,1fr)_auto] gap-2 items-end">
          <label className="space-y-1 min-w-0">
            <span className="text-[10px] font-bold uppercase text-slate-500">Status</span>
            <Select
              value={status ?? TODOS}
              onValueChange={(v) => aplicar(() => setStatus(v === TODOS ? null : (v as StatusPedidoCompra)))}
            >
              <SelectTrigger className="bg-white h-9 min-w-0 [&>span]:truncate">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value={TODOS}>Todos</SelectItem>
                {STATUS_PEDIDO_COMPRA.map((s) => (
                  <SelectItem key={s.valor} value={s.valor}>
                    {s.rotulo}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </label>
          <div className="space-y-1 min-w-0">
            <span className="text-[10px] font-bold uppercase text-slate-500">Fornecedor</span>
            <div className="flex gap-1 min-w-0">
              <Button
                variant="outline"
                onClick={() => setModalFornecedor(true)}
                className="h-9 flex-1 min-w-0 justify-start gap-2 bg-white font-normal"
              >
                <Truck className="w-4 h-4 shrink-0 text-indigo-500" />
                <span className={`truncate ${fornecedor ? "text-slate-800" : "text-slate-400"}`}>{fornecedor?.nome ?? "Todos"}</span>
              </Button>
              {fornecedor && (
                <Button variant="ghost" size="icon" className="h-9 w-9" onClick={() => aplicar(() => setFornecedor(null))} aria-label="Remover filtro de fornecedor">
                  <X className="w-4 h-4" />
                </Button>
              )}
            </div>
          </div>
          <label className="space-y-1 min-w-0">
            <span className="text-[10px] font-bold uppercase text-slate-500">Pedido de</span>
            <Input type="date" value={de} onChange={(e) => aplicar(() => setDe(e.target.value))} className="bg-white h-9" />
          </label>
          <label className="space-y-1 min-w-0">
            <span className="text-[10px] font-bold uppercase text-slate-500">até</span>
            <Input type="date" value={ate} onChange={(e) => aplicar(() => setAte(e.target.value))} className="bg-white h-9" />
          </label>
          <Button variant="ghost" size="sm" onClick={limparFiltros} disabled={!comFiltro} className="h-9">
            Limpar
          </Button>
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
          Nenhuma ordem de compra{busca.termo || comFiltro ? " com essa busca e filtros" : ""}.
        </p>
      ) : (
        <>
          {/* Tabela (telas médias e grandes) */}
          <div className="hidden md:block bg-white border border-slate-200 rounded-xl overflow-x-auto">
            <table className="w-full text-sm text-left">
              <thead className="bg-slate-50 text-[10px] uppercase tracking-wider text-slate-500">
                <tr>
                  <th className="p-3 font-semibold">Ordem</th>
                  <th className="p-3 font-semibold">Fornecedor</th>
                  <th className="p-3 font-semibold">Status</th>
                  <th className="p-3 font-semibold">Recebido / pedido</th>
                  <th className="p-3 font-semibold">Previsão</th>
                  <th className="p-3 font-semibold text-right">Valor previsto</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {busca.rows.map((p) => (
                  <tr key={p.id} onClick={() => onAbrir(p.id)} className="hover:bg-slate-50 cursor-pointer">
                    <td className="p-3">
                      <p className="font-mono font-bold text-indigo-700">{formatarNumeroPedido(p.numero_pedido)}</p>
                      <p className="text-[11px] text-slate-500">{formatarData(p.data_pedido)} · {p.qtd_itens} item(ns)</p>
                    </td>
                    <td className="p-3 max-w-xs">
                      <p className="truncate text-slate-800" title={p.fornecedor_nome ?? ""}>
                        {p.fornecedor_nome || <span className="text-slate-400 italic">Sem fornecedor</span>}
                      </p>
                    </td>
                    <td className="p-3">
                      <StatusPedidoBadge status={p.status} />
                    </td>
                    <td className="p-3">
                      <ProgressoRecebimento recebido={p.qtd_recebida} pedido={p.qtd_pedida} />
                    </td>
                    <td className="p-3 text-xs whitespace-nowrap">{previsao(p)}</td>
                    <td className="p-3 text-right font-semibold text-slate-800 whitespace-nowrap">{formatarMoeda(p.valor_total)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {/* Cards (celular) */}
          <div className="md:hidden space-y-2">
            {busca.rows.map((p) => (
              <button
                key={p.id}
                type="button"
                onClick={() => onAbrir(p.id)}
                className="w-full text-left bg-white border border-slate-200 rounded-xl p-3 space-y-2 hover:border-indigo-300"
              >
                <div className="flex items-start justify-between gap-2">
                  <div className="min-w-0">
                    <p className="font-mono font-bold text-indigo-700">{formatarNumeroPedido(p.numero_pedido)}</p>
                    <p className="text-sm text-slate-800 truncate">{p.fornecedor_nome || "Sem fornecedor"}</p>
                  </div>
                  <StatusPedidoBadge status={p.status} />
                </div>
                <div className="flex items-end justify-between gap-2">
                  <ProgressoRecebimento recebido={p.qtd_recebida} pedido={p.qtd_pedida} />
                  <p className="font-semibold text-slate-800">{formatarMoeda(p.valor_total)}</p>
                </div>
                <div className="flex items-center justify-between text-[11px] text-slate-500">
                  <span>
                    {formatarData(p.data_pedido)} · {p.qtd_itens} item(ns)
                  </span>
                  {previsao(p)}
                </div>
              </button>
            ))}
          </div>
        </>
      )}

      <div className="flex items-center justify-between text-xs text-slate-500">
        <span>
          {busca.total} ordem(ns) · Página {busca.pagina + 1} de {busca.totalPaginas}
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

      <FornecedorSearchModal
        isOpen={modalFornecedor}
        onClose={() => setModalFornecedor(false)}
        onSelect={(f) => aplicar(() => setFornecedor({ id: f.id, nome: nomeFornecedor(f) }))}
        titulo="Filtrar por fornecedor"
        permitirCriar={false}
      />
    </div>
  );
}
