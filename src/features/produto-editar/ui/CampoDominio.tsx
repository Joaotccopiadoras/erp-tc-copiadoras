import { useState } from "react";
import { Tags, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { DOMINIOS, DominioSearchModal, type TipoDominio } from "@/entities/catalogo-dominio";
import type { RefNome } from "@/entities/produto";
import { Campo } from "./Campo";

interface Props {
  tipo: TipoDominio;
  valor: RefNome | null;
  onChange: (v: RefNome | null) => void;
}

/** Marca/categoria/família/perfil por modal paginado, com cadastro rápido do que faltar. */
export function CampoDominio({ tipo, valor, onChange }: Props) {
  const [aberto, setAberto] = useState(false);
  return (
    <Campo rotulo={DOMINIOS[tipo].singular}>
      <div className="flex gap-1">
        <Button
          type="button"
          variant="outline"
          onClick={() => setAberto(true)}
          className={`flex-1 min-w-0 justify-start bg-white ${valor ? "text-slate-800" : "text-slate-400 font-normal"}`}
        >
          <Tags className="w-4 h-4 mr-2 shrink-0" />
          <span className="truncate">{valor?.nome ?? "Escolher ou cadastrar..."}</span>
        </Button>
        {valor && (
          <Button type="button" variant="ghost" className="px-2" onClick={() => onChange(null)} aria-label={`Limpar ${DOMINIOS[tipo].singular}`}>
            <X className="w-4 h-4" />
          </Button>
        )}
      </div>
      <DominioSearchModal
        tipo={tipo}
        isOpen={aberto}
        permitirCriar
        onClose={() => setAberto(false)}
        onSelect={(d) => onChange({ id: d.id, nome: d.nome })}
      />
    </Campo>
  );
}
