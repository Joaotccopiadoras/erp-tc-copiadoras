import { useEffect, useState } from "react";
import { keepPreviousData, useQuery } from "@tanstack/react-query";

/** Padrão do ERP: 15 registros por página em listas e modais de busca. */
export const PAGE_SIZE = 15;

export interface PaginaResultado<T> {
  rows: T[];
  total: number;
}

export interface PaginaParams {
  termo: string;
  from: number;
  to: number;
}

export type BuscaPaginada<T> = (params: PaginaParams) => Promise<PaginaResultado<T>>;

interface Opcoes<T> {
  queryKey: readonly unknown[];
  fetcher: BuscaPaginada<T>;
  enabled?: boolean;
  debounceMs?: number;
}

/**
 * Busca paginada no servidor (.range + count exato), com debounce do termo.
 * Use com <PaginatedSearchModal /> ou em listas paginadas.
 */
export function usePaginatedSearch<T>({ queryKey, fetcher, enabled = true, debounceMs = 300 }: Opcoes<T>) {
  const [termo, setTermo] = useState("");
  const [termoAplicado, setTermoAplicado] = useState("");
  const [pagina, setPagina] = useState(0);

  useEffect(() => {
    const t = setTimeout(() => {
      setTermoAplicado(termo.trim());
      setPagina(0);
    }, debounceMs);
    return () => clearTimeout(t);
  }, [termo, debounceMs]);

  const query = useQuery({
    queryKey: [...queryKey, termoAplicado, pagina],
    queryFn: () =>
      fetcher({ termo: termoAplicado, from: pagina * PAGE_SIZE, to: pagina * PAGE_SIZE + PAGE_SIZE - 1 }),
    enabled,
    placeholderData: keepPreviousData,
    staleTime: 30_000,
  });

  const total = query.data?.total ?? 0;
  const totalPaginas = Math.max(1, Math.ceil(total / PAGE_SIZE));

  return {
    termo,
    setTermo,
    pagina,
    totalPaginas,
    total,
    rows: query.data?.rows ?? [],
    carregando: query.isFetching,
    erro: query.error as Error | null,
    paginaAnterior: () => setPagina((p) => Math.max(0, p - 1)),
    proximaPagina: () => setPagina((p) => Math.min(totalPaginas - 1, p + 1)),
    /** Volta à primeira página (ex.: ao mudar filtros externos ao termo). */
    primeiraPagina: () => setPagina(0),
    limpar: () => {
      setTermo("");
      setTermoAplicado("");
      setPagina(0);
    },
    refetch: query.refetch,
  };
}

export type PaginatedSearchState<T> = ReturnType<typeof usePaginatedSearch<T>>;
