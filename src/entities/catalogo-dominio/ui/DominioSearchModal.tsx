import { useMemo, useState } from "react";
import { Loader2, Plus, Tags } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { buscarDominio, criarDominio } from "../api/dominioApi";
import { DOMINIOS, type DominioCatalogo, type TipoDominio } from "../model/types";

interface Props {
  tipo: TipoDominio;
  isOpen: boolean;
  onClose: () => void;
  onSelect: (item: DominioCatalogo) => void;
  /** Mostra "Cadastrar «termo»" para criar na hora o que não foi encontrado. */
  permitirCriar?: boolean;
}

/** Escolha de marca/categoria/família/perfil, 15 por página com busca no servidor. */
export function DominioSearchModal({ tipo, isOpen, onClose, onSelect, permitirCriar = false }: Props) {
  const fetcher = useMemo(() => buscarDominio(tipo), [tipo]);
  const busca = usePaginatedSearch<DominioCatalogo>({
    queryKey: ["catalogo-dominio", tipo],
    fetcher,
    enabled: isOpen,
  });
  const [criando, setCriando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const termo = busca.termo.trim();
  const jaExiste = busca.rows.some((d) => d.nome.toLowerCase() === termo.toLowerCase());

  const fechar = () => {
    busca.limpar();
    setErro(null);
    onClose();
  };

  const escolher = (d: DominioCatalogo) => {
    onSelect(d);
    fechar();
  };

  const criar = async () => {
    setCriando(true);
    setErro(null);
    try {
      escolher(await criarDominio(tipo, termo));
    } catch (e) {
      setErro(mensagemErro(e));
    } finally {
      setCriando(false);
    }
  };

  return (
    <PaginatedSearchModal
      isOpen={isOpen}
      onClose={fechar}
      title={DOMINIOS[tipo].plural}
      placeholder={`Buscar ${DOMINIOS[tipo].singular.toLowerCase()}...`}
      icon={<Tags className="w-5 h-5" />}
      busca={busca}
      getKey={(d) => d.id}
      acaoExtra={
        permitirCriar && termo && !jaExiste ? (
          <div className="px-4 pb-2 space-y-1">
            <Button type="button" variant="outline" size="sm" onClick={criar} disabled={criando} className="w-full justify-start">
              {criando ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : <Plus className="w-4 h-4 mr-2" />}
              Cadastrar “{termo}”
            </Button>
            {erro && <p className="text-xs text-red-700">{erro}</p>}
          </div>
        ) : undefined
      }
      renderItem={(d) => (
        <SearchModalItem title={d.nome} icon={<Tags className="w-4 h-4" />} colorClass="indigo" onClick={() => escolher(d)} />
      )}
    />
  );
}
