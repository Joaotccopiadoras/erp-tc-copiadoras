import { useState } from "react";
import { Loader2, Package, Send, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { parseDecimalBR } from "@/shared/lib/format";
import { ProdutoSearchModal, type ProdutoResumo } from "@/entities/produto";
import { PRIORIDADES_REQUISICAO, formatarNumeroOsr, type PrioridadeRequisicao } from "@/entities/osr";
import { useRequisitarInsumo } from "../model/useRequisitarInsumo";

interface Props {
  ordem: { id: string; numero_osr: number };
  onFechar: () => void;
}

/**
 * Pede um insumo ao estoque a partir da OSR (requisição "Insumo p/ Recondicionamento"
 * com a referência OSR-xxxxxx). Formulário em linha: o modal de busca de produtos
 * abre por cima sem conflito com diálogos.
 */
export function RequisitarInsumoForm({ ordem, onFechar }: Props) {
  const requisitar = useRequisitarInsumo();
  const [produto, setProduto] = useState<ProdutoResumo | null>(null);
  const [quantidade, setQuantidade] = useState("1");
  const [prioridade, setPrioridade] = useState<PrioridadeRequisicao>("Normal");
  const [buscando, setBuscando] = useState(false);

  const enviar = () =>
    requisitar.mutate(
      { ordemId: ordem.id, produtoId: produto?.id ?? "", quantidade: parseDecimalBR(quantidade), prioridade },
      { onSuccess: onFechar },
    );

  return (
    <div className="bg-white rounded-xl border border-violet-200 p-3 space-y-3 animate-in fade-in duration-150">
      <div className="flex items-center justify-between gap-2">
        <p className="text-sm font-bold text-slate-800">Requisitar insumo ao estoque</p>
        <Button variant="ghost" size="icon" onClick={onFechar} disabled={requisitar.isPending} className="h-7 w-7">
          <X className="w-4 h-4" />
        </Button>
      </div>

      <div className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_7rem_9rem] gap-2 sm:items-end">
        <div className="space-y-1 min-w-0">
          <label className="text-[11px] font-bold uppercase text-slate-700">Insumo *</label>
          <button
            type="button"
            onClick={() => setBuscando(true)}
            className={`w-full min-w-0 h-9 text-left px-3 rounded-md border bg-white text-sm hover:bg-slate-50 flex items-center gap-2 ${
              produto ? "border-slate-300" : "border-dashed border-slate-300 text-slate-400"
            }`}
          >
            <Package className="w-4 h-4 shrink-0 text-violet-600" />
            <span className="truncate">
              {produto ? `${produto.sku ? `${produto.sku} · ` : ""}${produto.nome}` : "Buscar no catálogo..."}
            </span>
          </button>
        </div>
        <div className="space-y-1">
          <label className="text-[11px] font-bold uppercase text-slate-700">Quantidade *</label>
          <Input
            inputMode="decimal"
            value={quantidade}
            onChange={(e) => setQuantidade(e.target.value)}
            className="bg-white h-9 text-right"
          />
        </div>
        <div className="space-y-1">
          <label className="text-[11px] font-bold uppercase text-slate-700">Prioridade</label>
          <Select value={prioridade} onValueChange={(v) => setPrioridade(v as PrioridadeRequisicao)}>
            <SelectTrigger className="bg-white h-9">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {PRIORIDADES_REQUISICAO.map((p) => (
                <SelectItem key={p} value={p}>
                  {p}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>
      </div>

      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="text-[11px] text-slate-500">
          Referência: <strong className="font-mono text-violet-700">{formatarNumeroOsr(ordem.numero_osr)}</strong> ·
          quantidade na unidade de estoque (ex.: 1 frasco). O estoquista atende em Requisições.
        </p>
        <Button
          size="sm"
          onClick={enviar}
          disabled={requisitar.isPending}
          className="gap-1 bg-violet-600 hover:bg-violet-700 text-white"
        >
          {requisitar.isPending ? <Loader2 className="w-3 h-3 animate-spin" /> : <Send className="w-3 h-3" />}
          Enviar requisição
        </Button>
      </div>

      <ProdutoSearchModal isOpen={buscando} onClose={() => setBuscando(false)} onSelect={setProduto} />
    </div>
  );
}
