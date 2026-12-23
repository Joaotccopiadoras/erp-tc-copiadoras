import { useState } from "react";
import { Loader2, Plus, Printer, Tags, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { buscarMarcasEquipamento, buscarModelosEquipamento, criarModeloEquipamento } from "../api/dominioApi";
import { rotuloModelo, type DominioCatalogo, type ModeloEquipamento } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (modelo: ModeloEquipamento) => void;
  /** Ids já escolhidos (aparecem marcados e não se repetem). */
  selecionados?: string[];
}

/**
 * Modelos de equipamento, 15 por página com busca no servidor, com cadastro
 * rápido do modelo (e escolha opcional da marca) quando não encontrado.
 */
export function ModeloSearchModal({ isOpen, onClose, onSelect, selecionados = [] }: Props) {
  const busca = usePaginatedSearch<ModeloEquipamento>({
    queryKey: ["catalogo-dominio", "modelos"],
    fetcher: buscarModelosEquipamento,
    enabled: isOpen,
  });
  const [marca, setMarca] = useState<DominioCatalogo | null>(null);
  const [escolhendoMarca, setEscolhendoMarca] = useState(false);
  const [criando, setCriando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const marcas = usePaginatedSearch<DominioCatalogo>({
    queryKey: ["catalogo-dominio", "marcas-equipamento"],
    fetcher: buscarMarcasEquipamento,
    enabled: escolhendoMarca,
  });
  const termo = busca.termo.trim();

  const fechar = () => {
    busca.limpar();
    setMarca(null);
    setErro(null);
    onClose();
  };

  const criar = async () => {
    setCriando(true);
    setErro(null);
    try {
      const m = await criarModeloEquipamento(termo, marca);
      onSelect(m);
      busca.limpar();
      busca.refetch();
    } catch (e) {
      setErro(mensagemErro(e));
    } finally {
      setCriando(false);
    }
  };

  return (
    <>
      <PaginatedSearchModal
        isOpen={isOpen && !escolhendoMarca}
        onClose={fechar}
        title="Modelos de equipamento"
        placeholder="Buscar modelo (ex.: MP 4055)..."
        icon={<Printer className="w-5 h-5" />}
        busca={busca}
        getKey={(m) => m.id}
        acaoExtra={
          termo ? (
            <div className="px-4 pb-2 space-y-1.5">
              <div className="flex gap-1.5">
                <Button type="button" variant="outline" size="sm" onClick={() => setEscolhendoMarca(true)} className="min-w-0 flex-1 justify-start">
                  <Tags className="w-4 h-4 mr-2 shrink-0" />
                  <span className="truncate">{marca ? `Marca: ${marca.nome}` : "Marca do modelo (opcional)"}</span>
                </Button>
                {marca && (
                  <Button type="button" variant="ghost" size="sm" onClick={() => setMarca(null)} aria-label="Limpar marca">
                    <X className="w-4 h-4" />
                  </Button>
                )}
              </div>
              <Button type="button" variant="outline" size="sm" onClick={criar} disabled={criando} className="w-full justify-start">
                {criando ? <Loader2 className="w-4 h-4 mr-2 animate-spin" /> : <Plus className="w-4 h-4 mr-2" />}
                Cadastrar modelo “{marca ? `${marca.nome} ` : ""}
                {termo}”
              </Button>
              {erro && <p className="text-xs text-red-700">{erro}</p>}
            </div>
          ) : undefined
        }
        renderItem={(m) => {
          const ja = selecionados.includes(m.id);
          return (
            <SearchModalItem
              title={rotuloModelo(m)}
              subtitle={ja ? "Já adicionado" : (m.codigo ?? undefined)}
              icon={<Printer className="w-4 h-4" />}
              colorClass="indigo"
              onClick={() => {
                if (!ja) onSelect(m);
              }}
            />
          );
        }}
      />
      <PaginatedSearchModal
        isOpen={escolhendoMarca}
        onClose={() => {
          marcas.limpar();
          setEscolhendoMarca(false);
        }}
        title="Marca do modelo"
        placeholder="Buscar marca..."
        icon={<Tags className="w-5 h-5" />}
        busca={marcas}
        getKey={(d) => d.id}
        renderItem={(d) => (
          <SearchModalItem
            title={d.nome}
            icon={<Tags className="w-4 h-4" />}
            colorClass="indigo"
            onClick={() => {
              setMarca(d);
              marcas.limpar();
              setEscolhendoMarca(false);
            }}
          />
        )}
      />
    </>
  );
}
