import { useMemo, useState } from "react";
import { ArrowRight, FileCog, Loader2, Pencil, Plus, Power, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Switch } from "@/shared/components/ui/switch";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarQuantidade, buscarFichas, type OsrFichaBusca } from "@/entities/osr";
import { FichaTecnicaForm, useFichasTecnicas } from "@/features/osr-fichas-tecnicas";

function Produto({ nome, sku }: { nome: string; sku: string | null }) {
  return (
    <span className="truncate" title={nome}>
      {sku && <span className="font-mono font-bold mr-1">{sku}</span>}
      {nome}
    </span>
  );
}

function StatusFicha({ ativo }: { ativo: boolean }) {
  return (
    <span
      className={`text-[10px] font-bold uppercase px-2 py-0.5 rounded-full border ${
        ativo ? "bg-emerald-50 text-emerald-700 border-emerald-200" : "bg-slate-100 text-slate-500 border-slate-200"
      }`}
    >
      {ativo ? "Ativa" : "Inativa"}
    </span>
  );
}

/**
 * Fichas técnicas do recondicionamento: grade paginada no servidor (15 por página),
 * com busca por carcaça ou produto final, cadastro, edição e ativação/desativação.
 */
export function FichasTecnicasPainel() {
  const [editando, setEditando] = useState<{ id: string | null } | null>(null);
  const [incluirInativas, setIncluirInativas] = useState(false);
  const { alterarAtivo } = useFichasTecnicas();

  const fetcher = useMemo(() => buscarFichas(incluirInativas), [incluirInativas]);
  const busca = usePaginatedSearch<OsrFichaBusca>({
    queryKey: ["osr", "fichas", "grade", incluirInativas],
    fetcher,
  });

  if (editando) {
    return <FichaTecnicaForm key={editando.id ?? "nova"} fichaId={editando.id} onFechar={() => setEditando(null)} />;
  }

  const acoes = (f: OsrFichaBusca) => (
    <div className="flex items-center gap-1">
      <Button
        size="sm"
        variant="ghost"
        onClick={() => setEditando({ id: f.id })}
        className="h-7 text-[11px] gap-1 text-violet-700 hover:bg-violet-50"
      >
        <Pencil className="w-3 h-3" /> Editar
      </Button>
      <Button
        size="sm"
        variant="ghost"
        disabled={alterarAtivo.isPending}
        onClick={() => alterarAtivo.mutate({ id: f.id, ativo: !f.ativo })}
        className={`h-7 text-[11px] gap-1 ${f.ativo ? "text-slate-500 hover:bg-slate-100" : "text-emerald-700 hover:bg-emerald-50"}`}
      >
        <Power className="w-3 h-3" /> {f.ativo ? "Desativar" : "Reativar"}
      </Button>
    </div>
  );

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden animate-in fade-in duration-200">
      <div className="p-3 sm:p-4 border-b bg-slate-50 flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-bold text-slate-700 flex items-center gap-2">
          <FileCog className="w-5 h-5 text-violet-600" /> Fichas técnicas
          <span className="text-xs font-bold text-slate-500 flex items-center gap-1">
            {busca.carregando && <Loader2 className="w-3 h-3 animate-spin" />}
            {busca.total}
          </span>
        </h3>
        <Button onClick={() => setEditando({ id: null })} className="gap-2 bg-violet-600 hover:bg-violet-700 text-white">
          <Plus className="w-4 h-4" /> Nova ficha
        </Button>
      </div>

      <div className="p-3 sm:p-4 border-b flex flex-col md:flex-row md:items-center gap-3">
        <div className="relative w-full md:w-96">
          <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="Carcaça ou produto final (nome, SKU, modelo)..."
            className="pl-9 bg-white"
          />
        </div>
        <label className="flex items-center gap-2 text-sm font-medium text-slate-700 cursor-pointer">
          <Switch checked={incluirInativas} onCheckedChange={setIncluirInativas} />
          Incluir inativas
        </label>
      </div>

      {busca.erro ? (
        <p className="p-6 text-sm text-red-600">Erro ao carregar: {busca.erro.message}</p>
      ) : busca.rows.length === 0 ? (
        <p className="p-10 text-center text-sm text-slate-400">
          {busca.carregando ? "Carregando..." : "Nenhuma ficha técnica encontrada."}
        </p>
      ) : (
        <>
          {/* Desktop: tabela */}
          <div className="hidden md:block overflow-x-auto">
            <table className="w-full text-sm table-fixed">
              <thead className="bg-slate-50 text-[11px] uppercase text-slate-500">
                <tr>
                  <th className="text-left font-bold px-4 py-2 w-[32%]">Carcaça (origem)</th>
                  <th className="w-6" />
                  <th className="text-left font-bold px-4 py-2 w-[32%]">Produto final</th>
                  <th className="text-center font-bold px-2 py-2">Insumos</th>
                  <th className="text-center font-bold px-2 py-2">Saldo carcaça</th>
                  <th className="text-center font-bold px-2 py-2">Status</th>
                  <th className="px-2 py-2 w-48" />
                </tr>
              </thead>
              <tbody className="divide-y">
                {busca.rows.map((f) => (
                  <tr key={f.id} className={f.ativo ? "" : "bg-slate-50/70 text-slate-500"}>
                    <td className="px-4 py-2">
                      <Produto nome={f.origem_nome} sku={f.origem_sku} />
                    </td>
                    <td>
                      <ArrowRight className="w-4 h-4 text-slate-400" />
                    </td>
                    <td className="px-4 py-2">
                      <Produto nome={f.final_nome} sku={f.final_sku} />
                    </td>
                    <td className="px-2 py-2 text-center">{f.total_insumos}</td>
                    <td className={`px-2 py-2 text-center font-mono ${f.origem_estoque < 1 ? "text-red-600 font-bold" : ""}`}>
                      {formatarQuantidade(f.origem_estoque)}
                    </td>
                    <td className="px-2 py-2 text-center">
                      <StatusFicha ativo={f.ativo} />
                    </td>
                    <td className="px-2 py-2">{acoes(f)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {/* Celular: cards */}
          <div className="md:hidden p-3 space-y-2">
            {busca.rows.map((f) => (
              <div key={f.id} className="bg-white p-3 rounded-xl border border-slate-200 shadow-sm space-y-2">
                <div className="flex items-center justify-between gap-2">
                  <StatusFicha ativo={f.ativo} />
                  <span className="text-[11px] text-slate-500">
                    {f.total_insumos} insumo(s) · saldo carcaça{" "}
                    <strong className={f.origem_estoque < 1 ? "text-red-600" : ""}>{formatarQuantidade(f.origem_estoque)}</strong>
                  </span>
                </div>
                <p className="text-sm flex flex-col gap-0.5">
                  <Produto nome={f.origem_nome} sku={f.origem_sku} />
                  <span className="flex items-center gap-1 text-emerald-700">
                    <ArrowRight className="w-3 h-3 shrink-0" />
                    <Produto nome={f.final_nome} sku={f.final_sku} />
                  </span>
                </p>
                {acoes(f)}
              </div>
            ))}
          </div>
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
