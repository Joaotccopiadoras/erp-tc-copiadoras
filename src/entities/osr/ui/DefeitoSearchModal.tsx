import { useState } from "react";
import { Bug, Plus } from "lucide-react";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { Button } from "@/shared/components/ui/button";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { buscarDefeitosPaginado, criarDefeito } from "../api/defeitosApi";
import type { OsrDefeito } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (defeito: OsrDefeito) => void;
}

export function DefeitoSearchModal({ isOpen, onClose, onSelect }: Props) {
  const [criando, setCriando] = useState(false);
  const busca = usePaginatedSearch<OsrDefeito>({
    queryKey: ["osr", "defeitos", "busca"],
    fetcher: buscarDefeitosPaginado,
    enabled: isOpen,
  });

  const fechar = () => {
    busca.limpar();
    onClose();
  };

  const termo = busca.termo.trim();
  const jaExiste = busca.rows.some((d) => d.descricao.toLowerCase() === termo.toLowerCase());

  const cadastrar = async () => {
    setCriando(true);
    try {
      const novo = await criarDefeito(termo);
      toast({ title: "Defeito cadastrado", description: novo.descricao });
      onSelect(novo);
      fechar();
    } catch (e) {
      toast({ title: "Erro ao cadastrar defeito", description: mensagemErro(e), variant: "destructive" });
    } finally {
      setCriando(false);
    }
  };

  return (
    <PaginatedSearchModal
      isOpen={isOpen}
      onClose={fechar}
      title="Selecionar defeito"
      placeholder="Pesquisar defeito (ex.: cilindro riscado, chip queimado)..."
      icon={<Bug className="w-5 h-5" />}
      busca={busca}
      vazio="Nenhum defeito encontrado. Digite a descrição e cadastre."
      acaoExtra={
        termo.length >= 3 && !jaExiste ? (
          <Button
            variant="outline"
            onClick={cadastrar}
            disabled={criando}
            className="w-full justify-start gap-2 border-dashed border-indigo-300 text-indigo-700 hover:bg-indigo-50 mb-2"
          >
            <Plus className="w-4 h-4" /> Cadastrar defeito "{termo}"
          </Button>
        ) : null
      }
      getKey={(d) => d.id}
      renderItem={(d) => (
        <SearchModalItem
          title={d.descricao}
          subtitle={
            <>
              {d.codigo && <span className="font-mono">{d.codigo}</span>}
              {d.categoria && <span className="uppercase">{d.categoria}</span>}
            </>
          }
          icon={<Bug className="w-4 h-4" />}
          colorClass="purple"
          onClick={() => {
            onSelect(d);
            fechar();
          }}
        />
      )}
    />
  );
}
