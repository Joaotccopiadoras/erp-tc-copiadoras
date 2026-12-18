import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { AlertTriangle, ArrowRight, FileCog, Loader2, Package, Plus, Save, Trash2, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { parseDecimalBR } from "@/shared/lib/format";
import { ProdutoSearchModal } from "@/entities/produto";
import {
  UNIDADES_MEDIDA,
  UNIDADE_MEDIDA_LABEL,
  buscarFichaDetalhe,
  type OsrFichaDetalhe,
  type OsrProdutoRef,
  type UnidadeMedida,
} from "@/entities/osr";
import { erroFicha, useFichasTecnicas, validarFicha } from "../model/useFichasTecnicas";
import type { SalvarFichaInput } from "../api/salvarFicha";

interface Props {
  /** null = nova ficha. */
  fichaId: string | null;
  onFechar: () => void;
}

interface InsumoRascunho {
  produto: OsrProdutoRef;
  quantidade: string;
  unidade: UnidadeMedida;
}

type Alvo = "origem" | "final" | "insumo";

function ProdutoCampo({
  rotulo,
  produto,
  onEscolher,
  cor,
}: {
  rotulo: string;
  produto: OsrProdutoRef | null;
  onEscolher: () => void;
  cor: string;
}) {
  return (
    <div className="space-y-1 min-w-0">
      <label className="text-[11px] font-bold uppercase text-slate-700">{rotulo} *</label>
      <button
        type="button"
        onClick={onEscolher}
        title={produto?.nome}
        className={`w-full min-w-0 min-h-9 text-left px-3 py-2 rounded-md border bg-white text-sm hover:bg-slate-50 flex items-center gap-2 ${
          produto ? "border-slate-300" : "border-dashed border-slate-300 text-slate-400"
        }`}
      >
        <Package className={`w-4 h-4 shrink-0 ${cor}`} />
        {produto ? (
          <span className="min-w-0 truncate">
            {produto.sku && <span className="font-mono font-bold mr-1">{produto.sku}</span>}
            {produto.nome}
          </span>
        ) : (
          "Buscar no catálogo..."
        )}
      </button>
    </div>
  );
}

/**
 * Cadastro / edição da ficha técnica: carcaça de origem → produto final + insumos previstos.
 * As quantidades previstas servem de sugestão no lançamento de consumo da bancada.
 */
export function FichaTecnicaForm({ fichaId, onFechar }: Props) {
  const { data: ficha, isLoading, error } = useQuery({
    queryKey: ["osr", "fichas", "detalhe", fichaId],
    queryFn: () => buscarFichaDetalhe(fichaId as string),
    enabled: !!fichaId,
    // Não recarregar por cima do que está sendo editado
    staleTime: Infinity,
    refetchOnWindowFocus: false,
  });

  if (fichaId && isLoading) {
    return <Loader2 className="w-6 h-6 animate-spin mx-auto my-10 text-slate-400" />;
  }
  if (error) {
    return <p className="p-4 text-sm text-red-600">Erro ao carregar a ficha: {(error as Error).message}</p>;
  }
  return <FichaTecnicaCampos fichaId={fichaId} ficha={fichaId ? ficha ?? null : null} onFechar={onFechar} />;
}

function FichaTecnicaCampos({ fichaId, ficha, onFechar }: Props & { ficha: OsrFichaDetalhe | null }) {
  const { salvar } = useFichasTecnicas();
  const [origem, setOrigem] = useState<OsrProdutoRef | null>(ficha?.origem ?? null);
  const [final, setFinal] = useState<OsrProdutoRef | null>(ficha?.final ?? null);
  const [tempoPadrao, setTempoPadrao] = useState(ficha?.tempo_padrao_min ? String(ficha.tempo_padrao_min) : "");
  const [observacoes, setObservacoes] = useState(ficha?.observacoes ?? "");
  const [insumos, setInsumos] = useState<InsumoRascunho[]>(() =>
    (ficha?.insumos ?? []).map((i) => ({
      produto: i.produto ?? { id: i.produto_id, nome: "Produto", sku: null },
      quantidade: String(i.quantidade_prevista).replace(".", ","),
      unidade: i.unidade_medida,
    })),
  );
  const [modal, setModal] = useState<Alvo | null>(null);

  const escolherProduto = (p: OsrProdutoRef) => {
    const ref = { id: p.id, nome: p.nome, sku: p.sku };
    if (modal === "origem") setOrigem(ref);
    else if (modal === "final") setFinal(ref);
    else if (modal === "insumo") {
      setInsumos((lista) =>
        lista.some((i) => i.produto.id === ref.id) ? lista : [...lista, { produto: ref, quantidade: "", unidade: "g" }],
      );
    }
  };

  const atualizarInsumo = (idx: number, patch: Partial<InsumoRascunho>) =>
    setInsumos((lista) => lista.map((i, n) => (n === idx ? { ...i, ...patch } : i)));

  const [erroLocal, setErroLocal] = useState<string | null>(null);
  // Erro visível na tela: validação local ou falha do servidor (o toast continua)
  const mensagemErroTela = erroLocal ?? (salvar.isError ? erroFicha(salvar.error) : null);

  const enviar = () => {
    const tempo = parseInt(tempoPadrao, 10);
    const input: SalvarFichaInput = {
        id: fichaId,
        produto_origem_id: origem?.id ?? "",
        produto_final_id: final?.id ?? "",
        tempo_padrao_min: tempoPadrao.trim() ? (Number.isFinite(tempo) ? tempo : 0) : null,
        observacoes: observacoes.trim() || null,
        insumos: insumos.map((i) => ({
          produto_id: i.produto.id,
          quantidade_prevista: parseDecimalBR(i.quantidade),
          unidade_medida: i.unidade,
        })),
    };
    const erro = validarFicha(input);
    setErroLocal(erro);
    salvar.reset();
    if (erro) return;
    salvar.mutate(input, { onSuccess: onFechar });
  };

  return (
    <div className="bg-white rounded-xl border shadow-sm p-4 space-y-4 animate-in fade-in duration-200">
      <div className="flex items-center justify-between gap-2">
        <h3 className="font-bold text-slate-800 flex items-center gap-2">
          <FileCog className="w-5 h-5 text-violet-600" /> {fichaId ? "Editar ficha técnica" : "Nova ficha técnica"}
        </h3>
        <Button variant="ghost" size="icon" onClick={onFechar} disabled={salvar.isPending}>
          <X className="w-5 h-5" />
        </Button>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] gap-3 md:items-end">
        <ProdutoCampo rotulo="Carcaça (produto de origem)" produto={origem} onEscolher={() => setModal("origem")} cor="text-red-500" />
        <ArrowRight className="hidden md:block w-5 h-5 text-slate-400 mb-2" />
        <ProdutoCampo rotulo="Produto final recondicionado" produto={final} onEscolher={() => setModal("final")} cor="text-emerald-600" />
      </div>
      <p className="text-[11px] text-slate-500">
        Ao concluir com sucesso um item de carcaça da empresa, o estoque baixa 1× a carcaça e dá entrada em 1× o produto
        final. Só pode haver uma ficha ativa por carcaça.
      </p>

      <div className="grid grid-cols-1 md:grid-cols-4 gap-3">
        <div className="space-y-1">
          <label className="text-[11px] font-bold uppercase text-slate-700">Tempo padrão (min)</label>
          <Input
            type="number"
            min={1}
            value={tempoPadrao}
            onChange={(e) => setTempoPadrao(e.target.value)}
            placeholder="Opcional"
            className="bg-white"
          />
        </div>
        <div className="space-y-1 md:col-span-3">
          <label className="text-[11px] font-bold uppercase text-slate-700">Observações</label>
          <Textarea
            value={observacoes}
            onChange={(e) => setObservacoes(e.target.value)}
            placeholder="Procedimento, cuidados, peças que costumam ser trocadas..."
            className="bg-white min-h-[40px] text-sm"
          />
        </div>
      </div>

      <div className="space-y-2">
        <div className="flex items-center justify-between gap-2">
          <p className="text-[11px] font-bold uppercase text-slate-700">Insumos previstos ({insumos.length})</p>
          <Button
            size="sm"
            variant="outline"
            onClick={() => setModal("insumo")}
            className="h-7 text-[11px] gap-1 text-violet-700 border-violet-200 hover:bg-violet-50"
          >
            <Plus className="w-3 h-3" /> Adicionar insumo
          </Button>
        </div>
        {insumos.length === 0 ? (
          <p className="text-xs text-slate-400 border border-dashed rounded-lg p-3 text-center">
            Nenhum insumo previsto. Ex.: 120 g de pó de toner, 1 un de lâmina.
          </p>
        ) : (
          <ul className="divide-y border rounded-lg">
            {insumos.map((i, idx) => (
              <li key={i.produto.id} className="p-2 flex flex-col sm:flex-row sm:items-center gap-2">
                <span className="flex-1 text-sm truncate">
                  {i.produto.sku && <span className="font-mono font-bold mr-1">{i.produto.sku}</span>}
                  {i.produto.nome}
                </span>
                <div className="flex items-center gap-2">
                  <Input
                    inputMode="decimal"
                    value={i.quantidade}
                    onChange={(e) => atualizarInsumo(idx, { quantidade: e.target.value })}
                    placeholder="Qtd."
                    className="bg-white h-8 w-24 text-right"
                  />
                  <Select value={i.unidade} onValueChange={(v) => atualizarInsumo(idx, { unidade: v as UnidadeMedida })}>
                    <SelectTrigger className="bg-white h-8 w-36">
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      {UNIDADES_MEDIDA.map((u) => (
                        <SelectItem key={u} value={u}>
                          {u} · {UNIDADE_MEDIDA_LABEL[u]}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                  <Button
                    size="icon"
                    variant="ghost"
                    onClick={() => setInsumos((lista) => lista.filter((_, n) => n !== idx))}
                    className="h-8 w-8 text-red-500 hover:bg-red-50"
                    title="Remover insumo"
                  >
                    <Trash2 className="w-4 h-4" />
                  </Button>
                </div>
              </li>
            ))}
          </ul>
        )}
      </div>

      {mensagemErroTela && (
        <div role="alert" className="flex items-start gap-2 text-sm text-red-700 bg-red-50 border border-red-200 rounded-lg p-3">
          <AlertTriangle className="w-4 h-4 mt-0.5 shrink-0" />
          <span>
            <strong>Não foi possível salvar a ficha técnica.</strong> {mensagemErroTela}
          </span>
        </div>
      )}

      <div className="flex justify-end gap-2 border-t pt-3">
        <Button variant="outline" onClick={onFechar} disabled={salvar.isPending}>
          Cancelar
        </Button>
        <Button onClick={enviar} disabled={salvar.isPending} className="gap-2 bg-violet-600 hover:bg-violet-700 text-white">
          {salvar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
          Salvar ficha
        </Button>
      </div>

      <ProdutoSearchModal isOpen={modal !== null} onClose={() => setModal(null)} onSelect={escolherProduto} />
    </div>
  );
}
