import React, { Fragment } from "react";
import { Loader2 } from "lucide-react";
import { SearchModal } from "./SearchModal";
import { Button } from "./button";
import type { PaginatedSearchState } from "@/shared/hooks/usePaginatedSearch";

interface PaginatedSearchModalProps<T> {
  isOpen: boolean;
  onClose: () => void;
  title: string;
  placeholder?: string;
  icon?: React.ReactNode;
  busca: PaginatedSearchState<T>;
  getKey: (row: T) => string;
  renderItem: (row: T) => React.ReactNode;
  /** Conteúdo exibido acima da lista (ex.: botão "Cadastrar novo"). */
  acaoExtra?: React.ReactNode;
  vazio?: string;
}

/**
 * SearchModal com busca no servidor e paginação de 15 registros.
 * Feche limpando o termo: `onClose={() => { busca.limpar(); fechar(); }}`.
 */
export function PaginatedSearchModal<T>({
  isOpen,
  onClose,
  title,
  placeholder,
  icon,
  busca,
  getKey,
  renderItem,
  acaoExtra,
  vazio = "Nenhum registro encontrado.",
}: PaginatedSearchModalProps<T>) {
  const { rows, carregando, erro, total, pagina, totalPaginas } = busca;

  return (
    <SearchModal
      isOpen={isOpen}
      onClose={onClose}
      title={`${title} · ${total} registro(s)`}
      placeholder={placeholder}
      icon={icon}
      searchValue={busca.termo}
      onSearchChange={busca.setTermo}
    >
      {acaoExtra}

      {erro ? (
        <p className="text-sm text-red-600 bg-red-50 border border-red-100 rounded-lg p-3">
          Erro ao carregar: {erro.message}
        </p>
      ) : carregando && rows.length === 0 ? (
        <div className="flex justify-center py-8">
          <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
        </div>
      ) : rows.length === 0 ? (
        <p className="text-center text-sm text-slate-400 py-8">{vazio}</p>
      ) : (
        <div className={carregando ? "space-y-2 opacity-60" : "space-y-2"}>
          {rows.map((row) => (
            <Fragment key={getKey(row)}>{renderItem(row)}</Fragment>
          ))}
        </div>
      )}

      {totalPaginas > 1 && (
        <div className="flex items-center justify-between pt-3 mt-2 border-t border-slate-200">
          <span className="text-xs text-slate-500">
            Página <strong className="text-slate-800">{pagina + 1}</strong> de {totalPaginas}
          </span>
          <div className="flex gap-2">
            <Button variant="outline" size="sm" onClick={busca.paginaAnterior} disabled={pagina === 0}>
              Anterior
            </Button>
            <Button variant="outline" size="sm" onClick={busca.proximaPagina} disabled={pagina >= totalPaginas - 1}>
              Próxima
            </Button>
          </div>
        </div>
      )}
    </SearchModal>
  );
}
