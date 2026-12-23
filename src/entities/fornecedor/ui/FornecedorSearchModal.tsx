import { useState } from "react";
import { Loader2, Plus, Truck, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { PaginatedSearchModal } from "@/shared/components/ui/PaginatedSearchModal";
import { SearchModalItem } from "@/shared/components/ui/SearchModal";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { buscarFornecedoresPaginado, criarFornecedorRapido } from "../api/fornecedorApi";
import { nomeFornecedor, type FornecedorResumo, type NovoFornecedor } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (fornecedor: FornecedorResumo) => void;
  titulo?: string;
  /** Mostra o cadastro rápido (razão social, fantasia, CNPJ, contato). */
  permitirCriar?: boolean;
}

const VAZIO: NovoFornecedor = { razao_social: "", nome_fantasia: "", cnpj_cpf: "", telefone: "", email: "" };

/** Busca de fornecedor, 15 por página no servidor, com cadastro rápido opcional. */
export function FornecedorSearchModal({ isOpen, onClose, onSelect, titulo = "Selecionar fornecedor", permitirCriar = true }: Props) {
  const busca = usePaginatedSearch<FornecedorResumo>({
    queryKey: ["fornecedores", "busca"],
    fetcher: buscarFornecedoresPaginado,
    enabled: isOpen,
  });
  const [criando, setCriando] = useState(false);
  const [novo, setNovo] = useState<NovoFornecedor>(VAZIO);
  const [salvando, setSalvando] = useState(false);

  const fechar = () => {
    busca.limpar();
    setCriando(false);
    setNovo(VAZIO);
    onClose();
  };

  const escolher = (f: FornecedorResumo) => {
    onSelect(f);
    fechar();
  };

  const abrirCadastro = () => {
    setNovo({ ...VAZIO, razao_social: busca.termo.trim() });
    setCriando(true);
  };

  const salvar = async () => {
    setSalvando(true);
    try {
      const f = await criarFornecedorRapido(novo);
      toast({ title: "Fornecedor cadastrado", description: nomeFornecedor(f) });
      escolher(f);
    } catch (e) {
      toast({ title: "Não foi possível cadastrar", description: mensagemErro(e), variant: "destructive" });
    } finally {
      setSalvando(false);
    }
  };

  const campo = (chave: keyof NovoFornecedor, rotulo: string, placeholder?: string) => (
    <label className="space-y-1 min-w-0">
      <span className="text-[11px] font-bold uppercase text-slate-500">{rotulo}</span>
      <Input
        value={novo[chave] ?? ""}
        onChange={(e) => setNovo((n) => ({ ...n, [chave]: e.target.value }))}
        placeholder={placeholder}
        className="bg-white h-9"
      />
    </label>
  );

  const acaoExtra = !permitirCriar ? null : criando ? (
    <div className="mb-3 p-3 rounded-xl border border-emerald-200 bg-emerald-50/50 space-y-3">
      <div className="flex items-center justify-between">
        <p className="text-sm font-semibold text-emerald-800">Cadastro rápido de fornecedor</p>
        <Button variant="ghost" size="sm" className="h-7 w-7 p-0" onClick={() => setCriando(false)} aria-label="Fechar cadastro">
          <X className="w-4 h-4" />
        </Button>
      </div>
      <div className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] gap-2">
        {campo("razao_social", "Razão social *")}
        {campo("nome_fantasia", "Nome fantasia")}
        {campo("cnpj_cpf", "CNPJ / CPF")}
        {campo("telefone", "Telefone")}
        {campo("email", "E-mail")}
      </div>
      <p className="text-[11px] text-slate-500">Endereço, IE e portal podem ser completados depois na tela de Fornecedores.</p>
      <div className="flex justify-end">
        <Button size="sm" onClick={salvar} disabled={salvando || novo.razao_social.trim().length < 2} className="gap-2">
          {salvando ? <Loader2 className="w-4 h-4 animate-spin" /> : <Plus className="w-4 h-4" />} Cadastrar e selecionar
        </Button>
      </div>
    </div>
  ) : (
    <div className="mb-3 flex justify-end">
      <Button variant="outline" size="sm" onClick={abrirCadastro} className="gap-2 bg-white">
        <Plus className="w-4 h-4" /> Cadastrar novo fornecedor
      </Button>
    </div>
  );

  return (
    <PaginatedSearchModal
      isOpen={isOpen}
      onClose={fechar}
      title={titulo}
      placeholder="Razão social, nome fantasia, CNPJ/CPF ou código..."
      icon={<Truck className="w-5 h-5" />}
      busca={busca}
      getKey={(f) => f.id}
      acaoExtra={acaoExtra}
      vazio="Nenhum fornecedor encontrado."
      renderItem={(f) => (
        <SearchModalItem
          title={nomeFornecedor(f)}
          subtitle={
            <>
              {f.nome_fantasia && f.razao_social !== f.nome_fantasia && <span className="truncate">{f.razao_social}</span>}
              {f.cnpj_cpf && <span className="font-mono">{f.cnpj_cpf}</span>}
              {f.is_transportadora && <span className="font-semibold text-indigo-600">Transportadora</span>}
            </>
          }
          icon={<Truck className="w-4 h-4" />}
          colorClass="indigo"
          onClick={() => escolher(f)}
        />
      )}
    />
  );
}
