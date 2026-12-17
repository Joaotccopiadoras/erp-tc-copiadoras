import { useMemo } from "react";
import { Recycle } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { buscarAtivos, descricaoAtivo } from "../api/ativosApi";
import { ORIGEM_CARCACA_LABEL } from "../model/status";
import type { OsrAtivo } from "../model/types";
import { OsrAtivoStatusBadge, TipoItemBadge } from "./OsrStatusBadge";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (ativo: OsrAtivo) => void;
  /** Histórico precisa enxergar descartados e sem condições; abertura de OSR não. */
  incluirDescartados?: boolean;
}

export function AtivoSearchModal({ isOpen, onClose, onSelect, incluirDescartados = false }: Props) {
  const fetcher = useMemo(() => buscarAtivos(incluirDescartados), [incluirDescartados]);
  const busca = usePaginatedSearch<OsrAtivo>({
    queryKey: ["osr", "ativos", "busca", incluirDescartados],
    fetcher,
    enabled: isOpen,
  });

  const fechar = () => {
    busca.limpar();
    onClose();
  };

  return (
    <PaginatedSearchModal
      isOpen={isOpen}
      onClose={fechar}
      title="Selecionar ativo recondicionável"
      placeholder="Nº de série, nº original, patrimônio ou descrição..."
      icon={<Recycle className="w-5 h-5" />}
      busca={busca}
      getKey={(a) => a.id}
      renderItem={(a) => (
        <SearchModalItem
          title={descricaoAtivo(a)}
          subtitle={
            <>
              <span className="font-mono font-bold">{a.numero_serie || "Sem nº TC"}</span>
              {a.numero_serie_original && <span className="font-mono">Orig.: {a.numero_serie_original}</span>}
              <TipoItemBadge tipo={a.tipo_item} />
              <span>{ORIGEM_CARCACA_LABEL[a.origem_carcaca]}</span>
              <OsrAtivoStatusBadge status={a.status} />
            </>
          }
          icon={<Recycle className="w-4 h-4" />}
          colorClass="emerald"
          onClick={() => {
            onSelect(a);
            fechar();
          }}
        />
      )}
    />
  );
}
