import { useMemo, useState } from "react";
import { FlaskConical, Inbox, Loader2, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Switch } from "@/shared/components/ui/switch";
import { usePaginatedSearch, type PaginatedSearchState } from "@/shared/hooks/usePaginatedSearch";
import { formatarData, formatarDataHora, formatarMoeda } from "@/shared/lib/format";
import { buscarLotesBancada, formatarQuantidade, type OsrBancadaLote } from "@/entities/osr";
import { buscarRequisicoesInsumoAReceber, type RequisicaoInsumoOsr } from "@/entities/requisicao";
import { ReceberLoteDialog } from "@/features/osr-bancada-receber";

function Rodape<T>({ busca }: { busca: PaginatedSearchState<T> }) {
  return (
    <div className="p-3 border-t flex items-center justify-between text-xs text-slate-500">
      <span>
        Página {busca.pagina + 1} de {busca.totalPaginas} · {busca.total} registro(s)
      </span>
      <div className="flex gap-2">
        <Button variant="outline" size="sm" disabled={busca.pagina === 0 || busca.carregando} onClick={busca.paginaAnterior}>
          Anterior
        </Button>
        <Button
          variant="outline"
          size="sm"
          disabled={busca.pagina >= busca.totalPaginas - 1 || busca.carregando}
          onClick={busca.proximaPagina}
        >
          Próxima
        </Button>
      </div>
    </div>
  );
}

function CampoBusca({ valor, onChange, placeholder }: { valor: string; onChange: (v: string) => void; placeholder: string }) {
  return (
    <div className="relative w-full md:w-96">
      <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
      <Input value={valor} onChange={(e) => onChange(e.target.value)} placeholder={placeholder} className="pl-9 bg-white" />
    </div>
  );
}

function Vazio({ carregando, texto }: { carregando: boolean; texto: string }) {
  return <p className="p-8 text-center text-sm text-slate-400">{carregando ? "Carregando..." : texto}</p>;
}

function AguardandoRecebimento() {
  const busca = usePaginatedSearch<RequisicaoInsumoOsr>({
    queryKey: ["osr", "bancada", "a-receber"],
    fetcher: buscarRequisicoesInsumoAReceber,
  });

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
      <div className="p-3 sm:p-4 border-b bg-slate-50 flex flex-col md:flex-row md:items-center justify-between gap-3">
        <h3 className="font-bold text-slate-700 flex items-center gap-2">
          <Inbox className="w-5 h-5 text-emerald-600" /> Atendidas aguardando recebimento
          <span className="text-xs font-bold text-slate-500 flex items-center gap-1">
            {busca.carregando && <Loader2 className="w-3 h-3 animate-spin" />}
            {busca.total}
          </span>
        </h3>
        <CampoBusca valor={busca.termo} onChange={busca.setTermo} placeholder="Insumo, referência (OSR-...) ou solicitante..." />
      </div>
      {busca.erro ? (
        <p className="p-6 text-sm text-red-600">Erro ao carregar: {busca.erro.message}</p>
      ) : busca.rows.length === 0 ? (
        <Vazio carregando={busca.carregando} texto="Nenhum insumo aguardando recebimento na bancada." />
      ) : (
        <ul className="divide-y">
          {busca.rows.map((r) => (
            <li key={r.id} className="p-3 sm:px-4 flex flex-col sm:flex-row sm:items-center justify-between gap-2">
              <div className="min-w-0">
                <p className="font-semibold text-sm text-slate-800 truncate">
                  {r.produto_texto} <span className="text-slate-500">× {formatarQuantidade(r.quantidade)}</span>
                </p>
                <p className="text-[11px] text-slate-500">
                  {r.documento_ref && <span className="font-mono font-bold text-violet-700 mr-1">{r.documento_ref}</span>}
                  {r.colaborador_nome} · atendida {formatarDataHora(r.data_atendimento)}
                </p>
              </div>
              <ReceberLoteDialog requisicao={r} />
            </li>
          ))}
        </ul>
      )}
      <Rodape busca={busca} />
    </div>
  );
}

function LotesBancada() {
  const [mostrarEsgotados, setMostrarEsgotados] = useState(false);
  const fetcher = useMemo(() => buscarLotesBancada(!mostrarEsgotados), [mostrarEsgotados]);
  const busca = usePaginatedSearch<OsrBancadaLote>({
    queryKey: ["osr", "bancada", "lotes", "grade", mostrarEsgotados],
    fetcher,
  });

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
      <div className="p-3 sm:p-4 border-b bg-slate-50 flex flex-col md:flex-row md:items-center justify-between gap-3">
        <h3 className="font-bold text-slate-700 flex items-center gap-2">
          <FlaskConical className="w-5 h-5 text-emerald-600" /> Lotes da bancada
          <span className="text-xs font-bold text-slate-500 flex items-center gap-1">
            {busca.carregando && <Loader2 className="w-3 h-3 animate-spin" />}
            {busca.total}
          </span>
        </h3>
        <div className="flex flex-col md:flex-row md:items-center gap-3">
          <label className="flex items-center gap-2 text-sm font-medium text-slate-700 cursor-pointer">
            <Switch checked={mostrarEsgotados} onCheckedChange={setMostrarEsgotados} />
            Mostrar esgotados
          </label>
          <CampoBusca valor={busca.termo} onChange={busca.setTermo} placeholder="Insumo, SKU ou referência (OSR-...)" />
        </div>
      </div>

      {busca.erro ? (
        <p className="p-6 text-sm text-red-600">Erro ao carregar: {busca.erro.message}</p>
      ) : busca.rows.length === 0 ? (
        <Vazio carregando={busca.carregando} texto="Nenhum lote na bancada." />
      ) : (
        <>
          <div className="hidden md:block overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="bg-slate-50 text-[11px] uppercase text-slate-500">
                <tr>
                  <th className="text-left font-bold px-4 py-2">Insumo</th>
                  <th className="text-right font-bold px-4 py-2">Saldo / inicial</th>
                  <th className="text-right font-bold px-4 py-2">Custo unitário</th>
                  <th className="text-left font-bold px-4 py-2">Referência</th>
                  <th className="text-left font-bold px-4 py-2">Recebido em</th>
                  <th className="text-center font-bold px-4 py-2">Status</th>
                </tr>
              </thead>
              <tbody className="divide-y">
                {busca.rows.map((l) => (
                  <tr key={l.id} className={l.status === "Esgotado" ? "text-slate-400" : ""}>
                    <td className="px-4 py-2 max-w-[320px] truncate" title={l.produto_nome}>
                      {l.produto_sku && <span className="font-mono font-bold mr-1">{l.produto_sku}</span>}
                      {l.produto_nome}
                    </td>
                    <td className="px-4 py-2 text-right font-mono whitespace-nowrap">
                      <strong>{formatarQuantidade(l.saldo)}</strong> / {formatarQuantidade(l.quantidade_inicial, l.unidade_medida)}
                    </td>
                    <td className="px-4 py-2 text-right whitespace-nowrap">
                      {formatarMoeda(l.custo_unitario)}/{l.unidade_medida}
                    </td>
                    <td className="px-4 py-2 font-mono text-xs text-violet-700">{l.documento_ref ?? "—"}</td>
                    <td className="px-4 py-2 whitespace-nowrap">{formatarData(l.recebido_em)}</td>
                    <td className="px-4 py-2 text-center">
                      <StatusLote status={l.status} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="md:hidden p-3 space-y-2">
            {busca.rows.map((l) => (
              <div key={l.id} className="p-3 rounded-xl border border-slate-200 shadow-sm space-y-1">
                <div className="flex items-center justify-between gap-2">
                  <p className="font-bold text-sm text-slate-800 truncate">{l.produto_nome}</p>
                  <StatusLote status={l.status} />
                </div>
                <p className="text-xs text-slate-600">
                  Saldo <strong>{formatarQuantidade(l.saldo, l.unidade_medida)}</strong> de{" "}
                  {formatarQuantidade(l.quantidade_inicial)} · {formatarMoeda(l.custo_unitario)}/{l.unidade_medida}
                </p>
                <p className="text-[11px] text-slate-500">
                  {l.documento_ref && <span className="font-mono text-violet-700 mr-1">{l.documento_ref}</span>}
                  Recebido {formatarData(l.recebido_em)}
                </p>
              </div>
            ))}
          </div>
        </>
      )}
      <Rodape busca={busca} />
    </div>
  );
}

function StatusLote({ status }: { status: OsrBancadaLote["status"] }) {
  return (
    <span
      className={`text-[10px] font-bold uppercase px-2 py-0.5 rounded-full border ${
        status === "Aberto" ? "bg-emerald-50 text-emerald-700 border-emerald-200" : "bg-slate-100 text-slate-500 border-slate-200"
      }`}
    >
      {status}
    </span>
  );
}

/**
 * Bancada fracionada: insumos atendidos pelo estoque aguardando recebimento e lotes em uso,
 * ambos paginados no servidor (15 por página) com busca direta.
 */
export function BancadaPainel() {
  return (
    <div className="space-y-4 animate-in fade-in duration-200">
      <AguardandoRecebimento />
      <LotesBancada />
    </div>
  );
}
