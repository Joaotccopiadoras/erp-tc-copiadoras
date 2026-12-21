import { useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Clock, Loader2, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarDataHora } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  PrioridadeReqBadge,
  RequisicaoStatusBadge,
  STATUS_REQ_ATENDIDO,
  STATUS_REQ_COMPRAS,
  STATUS_REQ_ENCAMINHADO_OSR,
  STATUS_REQ_NEGADO,
  STATUS_REQ_PENDENTE,
  buscarRequisicoesPaginado,
  contarRequisicoes,
  dataRequisicao,
  instanteUtc,
  type Requisicao,
} from "@/entities/requisicao";
import { AcoesRequisicao } from "@/features/req-atender";

/** Abas por status; "todas" = sem filtro. As duas primeiras mostram a contagem (caixa de entrada). */
const ABAS: { id: string; rotulo: string; status: string | null; contar?: boolean }[] = [
  { id: "pendentes", rotulo: "Pendentes", status: STATUS_REQ_PENDENTE, contar: true },
  { id: "compras", rotulo: "Em compras", status: STATUS_REQ_COMPRAS, contar: true },
  { id: "atendidas", rotulo: "Atendidas", status: STATUS_REQ_ATENDIDO },
  { id: "recond", rotulo: "Recondicionamento", status: STATUS_REQ_ENCAMINHADO_OSR },
  { id: "negadas", rotulo: "Negadas", status: STATUS_REQ_NEGADO },
  { id: "todas", rotulo: "Todas", status: null },
];

const qtd = (v: number | null | undefined) => Number(v ?? 0).toLocaleString("pt-BR", { maximumFractionDigits: 3 });

function Contagem({ status }: { status: string }) {
  const { data } = useQuery({
    queryKey: ["requisicoes", "contagem", status],
    queryFn: () => contarRequisicoes(status),
    staleTime: 30_000,
  });
  if (!data) return null;
  return <span className="ml-1 px-1.5 rounded-full bg-indigo-600 text-white text-[10px] font-bold">{data}</span>;
}

function Material({ r }: { r: Requisicao }) {
  const saldo = r.produto?.estoque_atual;
  const decidivel = r.status === STATUS_REQ_PENDENTE || r.status === STATUS_REQ_COMPRAS;
  return (
    <div className="min-w-0 space-y-1">
      <p className="font-bold text-indigo-700 text-sm break-words">
        {r.produto_texto ?? r.produto?.nome ?? "—"}
        <span className="ml-2 bg-indigo-100 text-indigo-800 px-2 py-0.5 rounded-full text-xs whitespace-nowrap">× {qtd(r.quantidade)}</span>
      </p>
      {r.motivo_aplicacao && <p className="text-xs text-slate-600 border-l-2 border-slate-300 pl-2 italic">{r.motivo_aplicacao}</p>}
      {r.documento_ref && (
        <p className="text-[11px] font-bold text-violet-700">
          Referência: <span className="font-mono">{r.documento_ref}</span>
        </p>
      )}
      {decidivel &&
        (r.produto ? (
          <p className={`text-[11px] font-bold ${saldo != null && saldo >= Number(r.quantidade) ? "text-emerald-600" : "text-red-500"}`}>
            Saldo atual na prateleira: {qtd(saldo)}
          </p>
        ) : (
          <p className="text-[11px] font-bold text-amber-600">Item não catalogado (avulso).</p>
        ))}
    </div>
  );
}

function Decisao({ r }: { r: Requisicao }) {
  if (r.status === STATUS_REQ_PENDENTE || r.status === STATUS_REQ_COMPRAS) {
    return (
      <div className="space-y-2">
        {r.status === STATUS_REQ_COMPRAS && r.observacoes_atendimento && (
          <p className="text-[11px] text-slate-500 italic">{r.observacoes_atendimento}</p>
        )}
        <AcoesRequisicao requisicao={r} />
      </div>
    );
  }
  return (
    <div className="text-[11px] text-slate-500 text-left bg-slate-50 p-2 rounded border border-slate-100">
      <p className="font-bold text-slate-700 flex items-center gap-1 mb-1">
        <Clock className="w-3 h-3" /> Resolvido em:
      </p>
      {formatarDataHora(instanteUtc(r.data_atendimento))}
      {r.observacoes_atendimento && <p className="mt-1 italic border-t pt-1 border-slate-200">{r.observacoes_atendimento}</p>}
    </div>
  );
}

function ListaRequisicoes({ status }: { status: string | null }) {
  const fetcher = useMemo(() => buscarRequisicoesPaginado(status), [status]);
  const busca = usePaginatedSearch<Requisicao>({ queryKey: ["requisicoes", "painel", status ?? "todas"], fetcher });

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
      <div className="p-3 sm:p-4 border-b flex items-center gap-3 bg-slate-50">
        <div className="relative w-full sm:w-80">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 h-4 w-4 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="Buscar item, solicitante, setor ou OSR..."
            className="pl-9 bg-white"
          />
        </div>
        {busca.carregando && <Loader2 className="w-4 h-4 animate-spin text-slate-400" />}
      </div>

      {busca.erro ? (
        <p className="p-6 text-sm text-red-600">Erro ao carregar as requisições: {mensagemErro(busca.erro)}</p>
      ) : busca.rows.length === 0 ? (
        <p className="p-12 text-center text-slate-500">{busca.carregando ? "Carregando..." : "Nenhuma requisição encontrada."}</p>
      ) : (
        <>
          <div className="hidden md:block overflow-x-auto">
            <table className="w-full text-left border-collapse table-fixed min-w-[900px]">
              <colgroup>
                <col className="w-24" />
                <col className="w-52" />
                <col />
                <col className="w-28" />
                <col className="w-40" />
                <col className="w-56" />
              </colgroup>
              <thead>
                <tr className="bg-slate-100 text-slate-600 text-xs uppercase tracking-wider">
                  <th className="px-4 py-3 font-semibold border-b text-center">Req</th>
                  <th className="px-4 py-3 font-semibold border-b">Solicitante / setor</th>
                  <th className="px-4 py-3 font-semibold border-b">Material solicitado</th>
                  <th className="px-4 py-3 font-semibold border-b text-center">Prioridade</th>
                  <th className="px-4 py-3 font-semibold border-b text-center">Status</th>
                  <th className="px-4 py-3 font-semibold border-b text-center">Decisão do estoquista</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {busca.rows.map((r) => (
                  <tr key={r.id} className="hover:bg-slate-50 align-top">
                    <td className="px-4 py-3 text-center font-bold text-slate-400 font-mono text-sm">#{r.id.slice(0, 4).toUpperCase()}</td>
                    <td className="px-4 py-3 min-w-0">
                      <p className="font-bold text-slate-800 text-sm leading-tight break-words">{r.colaborador_nome ?? "—"}</p>
                      <p className="text-[10px] font-bold text-slate-500 uppercase mt-0.5">{r.setor_solicitante}</p>
                      <p className="text-[10px] text-slate-400 mt-1">{formatarDataHora(dataRequisicao(r))}</p>
                    </td>
                    <td className="px-4 py-3 min-w-0 overflow-hidden">
                      <Material r={r} />
                    </td>
                    <td className="px-4 py-3 text-center">
                      <PrioridadeReqBadge prioridade={r.prioridade} />
                    </td>
                    <td className="px-4 py-3 text-center">
                      <RequisicaoStatusBadge status={r.status} />
                    </td>
                    <td className="px-4 py-3">
                      <Decisao r={r} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          <ul className="md:hidden divide-y">
            {busca.rows.map((r) => (
              <li key={r.id} className="p-3 space-y-2">
                <div className="flex items-center justify-between gap-2">
                  <span className="font-mono text-xs font-bold text-slate-400">#{r.id.slice(0, 4).toUpperCase()}</span>
                  <div className="flex gap-1">
                    <PrioridadeReqBadge prioridade={r.prioridade} />
                    <RequisicaoStatusBadge status={r.status} />
                  </div>
                </div>
                <p className="text-xs text-slate-600">
                  <strong className="text-slate-800">{r.colaborador_nome ?? "—"}</strong> · {r.setor_solicitante} ·{" "}
                  {formatarDataHora(dataRequisicao(r))}
                </p>
                <Material r={r} />
                <Decisao r={r} />
              </li>
            ))}
          </ul>
        </>
      )}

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
    </div>
  );
}

/** Painel do estoquista: requisições por status, 15 por página, busca no servidor. */
export function RequisicoesPainel() {
  const [aba, setAba] = useState(ABAS[0].id);
  const atual = ABAS.find((a) => a.id === aba) ?? ABAS[0];

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap gap-1 bg-slate-100 p-1 rounded-lg w-fit">
        {ABAS.map((a) => (
          <button
            key={a.id}
            type="button"
            onClick={() => setAba(a.id)}
            className={`px-3 py-1.5 text-sm font-semibold rounded-md flex items-center ${
              aba === a.id ? "bg-white shadow-sm text-indigo-700" : "text-slate-600 hover:text-slate-900"
            }`}
          >
            {a.rotulo}
            {a.contar && a.status && <Contagem status={a.status} />}
          </button>
        ))}
      </div>
      {/* key: cada aba tem busca e página próprias */}
      <ListaRequisicoes key={atual.id} status={atual.status} />
    </div>
  );
}
