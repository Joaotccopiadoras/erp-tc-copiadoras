import { useState } from "react";
import { Link2, Loader2, Unlink, Wrench } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { OstSearchModal, formatarNumeroOst } from "@/entities/ost";
import type { OsrOrdemDetalhe } from "@/entities/osr";
import { useVincularOst } from "../model/useVincularOst";

interface Props {
  ordem: Pick<OsrOrdemDetalhe, "id" | "status" | "origem" | "ost">;
}

/** Linha "OST" do cabeçalho da OSR: mostra a OST ligada e permite vincular, trocar ou remover. */
export function VincularOstOrdem({ ordem }: Props) {
  const [buscando, setBuscando] = useState(false);
  const vincular = useVincularOst();
  const podeEditar = ordem.status !== "Cancelada";
  // Aberta a partir da OST: o vínculo é a origem e não pode sair
  const podeRemover = podeEditar && ordem.origem !== "OST";

  return (
    <div className="flex flex-wrap items-center gap-2 min-w-0">
      <Wrench className="w-4 h-4 text-slate-400 shrink-0" />
      {ordem.ost ? (
        <span className="min-w-0 truncate" title={ordem.ost.equipamento ?? undefined}>
          <span className="font-mono font-bold mr-1">{formatarNumeroOst(ordem.ost.numero_os)}</span>
          {ordem.ost.equipamento}
          {ordem.ost.numero_serie && <span className="font-mono text-slate-500"> · S/N {ordem.ost.numero_serie}</span>}
          {ordem.origem === "OST" && <span className="ml-1 text-[10px] font-bold uppercase text-sky-700">origem</span>}
        </span>
      ) : (
        <span className="text-slate-500">Sem OST vinculada</span>
      )}
      {podeEditar && (
        <div className="flex items-center gap-1">
          <Button
            size="sm"
            variant="ghost"
            onClick={() => setBuscando(true)}
            disabled={vincular.isPending}
            className="h-7 text-[11px] gap-1 text-indigo-700 hover:bg-indigo-50"
          >
            {vincular.isPending ? <Loader2 className="w-3 h-3 animate-spin" /> : <Link2 className="w-3 h-3" />}
            {ordem.ost ? "Trocar" : "Vincular OST"}
          </Button>
          {ordem.ost && podeRemover && (
            <Button
              size="sm"
              variant="ghost"
              onClick={() => vincular.mutate({ ordemId: ordem.id, ostId: null })}
              disabled={vincular.isPending}
              className="h-7 text-[11px] gap-1 text-slate-500 hover:bg-slate-100"
            >
              <Unlink className="w-3 h-3" /> Remover
            </Button>
          )}
        </div>
      )}
      <OstSearchModal
        isOpen={buscando}
        onClose={() => setBuscando(false)}
        titulo="Vincular OST à OSR"
        onSelect={(ost) => vincular.mutate({ ordemId: ordem.id, ostId: ost.id })}
      />
    </div>
  );
}
