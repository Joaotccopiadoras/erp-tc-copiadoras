import { useMemo, type ReactNode } from "react";
import { Loader2, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { usePaginatedSearch, type BuscaPaginada } from "@/shared/hooks/usePaginatedSearch";
import type { PeriodoIndicadores } from "@/entities/osr";

export interface Coluna<T> {
  titulo: string;
  /** Alinhamento numérico à direita. */
  numero?: boolean;
  classe?: string;
  render: (linha: T) => ReactNode;
}

interface Props<T> {
  chave: string;
  periodo: PeriodoIndicadores;
  buscar: (p: PeriodoIndicadores) => BuscaPaginada<T>;
  colunas: Coluna<T>[];
  chaveLinha: (linha: T) => string;
  placeholder: string;
  vazio: string;
  destaque?: (linha: T) => boolean;
  /** Título curto da linha no celular. */
  tituloCartao: (linha: T) => ReactNode;
}

/** Lista de um indicador: 15 por página, busca e paginação no servidor. */
export function ListaIndicador<T>({
  chave,
  periodo,
  buscar,
  colunas,
  chaveLinha,
  placeholder,
  vazio,
  destaque,
  tituloCartao,
}: Props<T>) {
  const fetcher = useMemo(() => buscar(periodo), [buscar, periodo]);
  const busca = usePaginatedSearch<T>({
    queryKey: ["osr", "indicadores", chave, periodo.inicio, periodo.fim],
    fetcher,
  });

  return (
    <div className="bg-white rounded-xl border border-slate-200 shadow-sm">
      <div className="p-3 border-b flex items-center gap-2">
        <div className="relative flex-1 max-w-sm">
          <Search className="w-4 h-4 absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder={placeholder}
            className="pl-8 bg-white"
          />
        </div>
        {busca.carregando && <Loader2 className="w-4 h-4 animate-spin text-slate-400" />}
      </div>

      {busca.erro ? (
        <p className="p-4 text-sm text-red-600">Erro ao carregar: {mensagemErro(busca.erro)}</p>
      ) : busca.rows.length === 0 ? (
        <p className="p-6 text-sm text-center text-slate-500">{busca.carregando ? "Carregando..." : vazio}</p>
      ) : (
        <>
          <div className="hidden md:block overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="bg-slate-50 text-[11px] uppercase text-slate-500">
                <tr>
                  {colunas.map((c) => (
                    <th key={c.titulo} className={`px-4 py-2 font-bold ${c.numero ? "text-right" : "text-left"}`}>
                      {c.titulo}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody className="divide-y">
                {busca.rows.map((l) => (
                  <tr key={chaveLinha(l)} className={destaque?.(l) ? "bg-amber-50/60" : undefined}>
                    {colunas.map((c) => (
                      <td
                        key={c.titulo}
                        className={`px-4 py-2 align-top ${c.numero ? "text-right tabular-nums whitespace-nowrap" : ""} ${c.classe ?? ""}`}
                      >
                        {c.render(l)}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          <ul className="md:hidden divide-y">
            {busca.rows.map((l) => (
              <li key={chaveLinha(l)} className={`p-3 space-y-1 ${destaque?.(l) ? "bg-amber-50/60" : ""}`}>
                <div className="font-semibold text-sm text-slate-800">{tituloCartao(l)}</div>
                <dl className="grid grid-cols-2 gap-x-3 gap-y-0.5 text-xs">
                  {colunas.slice(1).map((c) => (
                    <div key={c.titulo} className="contents">
                      <dt className="text-slate-500">{c.titulo}</dt>
                      <dd className="text-slate-800 text-right tabular-nums">{c.render(l)}</dd>
                    </div>
                  ))}
                </dl>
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
