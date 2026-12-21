import { Loader2, Search, Warehouse } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch, PAGE_SIZE } from "@/shared/hooks/usePaginatedSearch";
import { buscarLocaisEstoque, type LocalEstoque } from "@/entities/local-estoque";
import { LocalEstoqueDialog } from "@/features/local-estoque-salvar";
import { AlternarAtivoLocalButton } from "@/features/local-estoque-alternar-ativo";
import { ReordenarLocalButtons } from "@/features/local-estoque-reordenar";

function Selos({ local }: { local: LocalEstoque }) {
  const base = "text-[10px] font-bold uppercase px-2 py-0.5 rounded-full border whitespace-nowrap";
  return (
    <div className="flex flex-wrap gap-1">
      {local.permite_venda && <span className={`${base} bg-emerald-50 text-emerald-700 border-emerald-200`}>Venda</span>}
      {local.padrao_entrada && <span className={`${base} bg-sky-50 text-sky-700 border-sky-200`}>Entrada padrão</span>}
      {local.padrao_osr && <span className={`${base} bg-violet-50 text-violet-700 border-violet-200`}>OSR padrão</span>}
      {!local.permite_venda && !local.padrao_entrada && !local.padrao_osr && <span className="text-xs text-slate-400">—</span>}
    </div>
  );
}

function Status({ ativo }: { ativo: boolean }) {
  return ativo ? (
    <span className="text-[10px] font-bold uppercase px-2 py-0.5 rounded-full bg-emerald-100 text-emerald-800">Ativo</span>
  ) : (
    <span className="text-[10px] font-bold uppercase px-2 py-0.5 rounded-full bg-slate-200 text-slate-600">Inativo</span>
  );
}

/**
 * Configurações > Locais de Estoque (a página já é restrita a admin; o RLS também).
 * Lista paginada no servidor (15), busca por nome/código/descrição, ordem com ↑/↓,
 * criar/editar e ativar/inativar. Não há exclusão: local com saldo ou histórico só é inativado.
 */
export function LocaisEstoquePainel() {
  const busca = usePaginatedSearch<LocalEstoque>({
    queryKey: ["locais-estoque", "config"],
    fetcher: buscarLocaisEstoque,
  });
  const buscando = busca.termo.trim().length > 0;
  const posicao = (indice: number) => busca.pagina * PAGE_SIZE + indice;
  const extremos = (indice: number) => ({
    primeiro: posicao(indice) === 0,
    ultimo: posicao(indice) === busca.total - 1,
  });

  return (
    <div className="space-y-4 animate-in fade-in zoom-in-95 duration-200">
      <div className="flex flex-col md:flex-row md:items-end justify-between gap-3">
        <div>
          <h2 className="text-xl font-bold text-slate-800 flex items-center gap-2">
            <Warehouse className="w-5 h-5 text-indigo-600" /> Locais de Estoque
          </h2>
          <p className="text-sm text-slate-500">
            Onde o estoque fica guardado. A ordem aqui é a mesma das listas de entrada, transferência e saldo.
          </p>
        </div>
        <LocalEstoqueDialog />
      </div>

      <div className="bg-white rounded-xl border shadow-sm overflow-hidden">
        <div className="p-3 sm:p-4 border-b bg-slate-50 flex flex-col md:flex-row md:items-center justify-between gap-3">
          <span className="text-sm font-bold text-slate-700 flex items-center gap-2">
            {busca.carregando && <Loader2 className="w-4 h-4 animate-spin text-slate-400" />}
            {busca.total} local(is)
          </span>
          <div className="relative w-full md:w-96">
            <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
            <Input
              value={busca.termo}
              onChange={(e) => busca.setTermo(e.target.value)}
              placeholder="Buscar por nome, código ou descrição..."
              className="pl-9 bg-white"
            />
          </div>
        </div>
        {buscando && (
          <p className="px-4 py-2 text-xs text-amber-700 bg-amber-50 border-b">Limpe a busca para reordenar os locais.</p>
        )}

        {busca.erro ? (
          <p className="p-6 text-sm text-red-600">Erro ao carregar: {busca.erro.message}</p>
        ) : busca.rows.length === 0 ? (
          <p className="p-8 text-center text-sm text-slate-400">
            {busca.carregando ? "Carregando..." : buscando ? "Nenhum local encontrado." : "Nenhum local cadastrado."}
          </p>
        ) : (
          <>
            <div className="hidden md:block overflow-x-auto">
              <table className="w-full text-sm">
                <thead className="bg-slate-50 text-[11px] uppercase text-slate-500">
                  <tr>
                    <th className="text-left font-bold px-4 py-2 w-24">Ordem</th>
                    <th className="text-left font-bold px-4 py-2">Local</th>
                    <th className="text-left font-bold px-4 py-2">Uso</th>
                    <th className="text-center font-bold px-4 py-2">Status</th>
                    <th className="text-right font-bold px-4 py-2">Ações</th>
                  </tr>
                </thead>
                <tbody className="divide-y">
                  {busca.rows.map((l, i) => (
                    <tr key={l.id} className={l.ativo ? "" : "bg-slate-50/60 text-slate-500"}>
                      <td className="px-4 py-2">
                        <ReordenarLocalButtons local={l} {...extremos(i)} desabilitado={buscando} />
                      </td>
                      <td className="px-4 py-2 max-w-[360px]">
                        <p className="font-semibold text-slate-800 truncate" title={l.nome}>
                          {l.nome}
                          {l.codigo && <span className="ml-2 font-mono text-[11px] text-slate-500">{l.codigo}</span>}
                        </p>
                        {l.descricao && (
                          <p className="text-xs text-slate-500 truncate" title={l.descricao}>
                            {l.descricao}
                          </p>
                        )}
                      </td>
                      <td className="px-4 py-2">
                        <Selos local={l} />
                      </td>
                      <td className="px-4 py-2 text-center">
                        <Status ativo={l.ativo} />
                      </td>
                      <td className="px-4 py-2">
                        <div className="flex justify-end gap-1">
                          <LocalEstoqueDialog local={l} />
                          <AlternarAtivoLocalButton local={l} />
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            <ul className="md:hidden divide-y">
              {busca.rows.map((l, i) => (
                <li key={l.id} className={`p-3 space-y-2 ${l.ativo ? "" : "bg-slate-50/60"}`}>
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <p className="font-semibold text-slate-800 truncate">{l.nome}</p>
                      {l.codigo && <p className="font-mono text-[11px] text-slate-500">{l.codigo}</p>}
                      {l.descricao && <p className="text-xs text-slate-500 line-clamp-2">{l.descricao}</p>}
                    </div>
                    <Status ativo={l.ativo} />
                  </div>
                  <Selos local={l} />
                  <div className="flex items-center justify-between gap-2">
                    <ReordenarLocalButtons local={l} {...extremos(i)} desabilitado={buscando} />
                    <div className="flex gap-1">
                      <LocalEstoqueDialog local={l} />
                      <AlternarAtivoLocalButton local={l} />
                    </div>
                  </div>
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
    </div>
  );
}
