import { useEffect, useMemo, useState } from "react";
import { AlertTriangle, Loader2, Plus, Save, Trash2, Truck, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import { toast } from "@/shared/hooks/use-toast";
import { formatarMoeda } from "@/shared/lib/format";
import { FornecedorSearchModal, nomeFornecedor } from "@/entities/fornecedor";
import { ProdutoSearchModal, type ProdutoCatalogo } from "@/entities/produto";
import type { PedidoCompraDetalhe } from "@/entities/pedido-compra";
import {
  formularioInicial,
  paraCampo,
  paraPayload,
  totalItem,
  totalPedido,
  validarFormulario,
  type FormularioPedido,
  type ItemFormulario,
} from "../model/formulario";
import { useSalvarPedidoCompra } from "../model/useSalvarPedidoCompra";

interface Props {
  /** null = nova ordem. Só RASCUNHO chega aqui (o servidor recusa os demais). */
  pedido: PedidoCompraDetalhe | null;
  onSalvo: (id: string, criado: boolean) => void;
  /** Avisa o pai quando há alteração não salva (ex.: bloquear "Enviar"). */
  onAlterado?: (alterado: boolean) => void;
}

/** Cabeçalho e itens da ordem de compra em rascunho (fn_log_pedido_compra_salvar). */
export function PedidoCompraForm({ pedido, onSalvo, onAlterado }: Props) {
  const inicial = useMemo(() => formularioInicial(pedido), [pedido]);
  const [form, setForm] = useState<FormularioPedido>(inicial);
  const [modalFornecedor, setModalFornecedor] = useState(false);
  const [modalProduto, setModalProduto] = useState(false);
  const salvar = useSalvarPedidoCompra();

  const alterado = useMemo(() => JSON.stringify(form) !== JSON.stringify(inicial), [form, inicial]);
  useEffect(() => onAlterado?.(alterado), [alterado, onAlterado]);

  const erros = validarFormulario(form);
  const atualizar = (parcial: Partial<FormularioPedido>) => setForm((f) => ({ ...f, ...parcial }));
  const atualizarItem = (produtoId: string, parcial: Partial<ItemFormulario>) =>
    setForm((f) => ({ ...f, itens: f.itens.map((i) => (i.produto_id === produtoId ? { ...i, ...parcial } : i)) }));

  const adicionarProduto = (p: ProdutoCatalogo) => {
    if (form.itens.some((i) => i.produto_id === p.id)) {
      toast({ title: "Produto já está na ordem", description: "Ajuste a quantidade na linha existente." });
      return;
    }
    const custo = p.ultimo_custo || p.custo_medio || 0;
    setForm((f) => ({
      ...f,
      itens: [
        ...f.itens,
        {
          produto_id: p.id,
          nome: p.nome,
          sku: p.sku,
          unidade_medida: p.unidade_medida,
          quantidade: "1",
          custo: paraCampo(custo),
          previsao_entrega: "",
          observacao: "",
        },
      ],
    }));
  };

  const enviar = () => {
    if (erros.length) return;
    salvar.mutate(paraPayload(form, pedido?.id ?? null), {
      onSuccess: (r) => onSalvo(r.id, r.criado),
    });
  };

  const rotulo = "text-[11px] font-bold uppercase text-slate-500";

  return (
    <div className="space-y-4">
      <section className="bg-white border border-slate-200 rounded-xl p-4 space-y-3">
        <h2 className="text-sm font-bold text-slate-700">Cabeçalho</h2>
        <div className="grid grid-cols-1 md:grid-cols-[minmax(0,2fr)_minmax(0,1fr)_minmax(0,1fr)] gap-3">
          <div className="space-y-1 min-w-0">
            <span className={rotulo}>Fornecedor</span>
            <div className="flex gap-2 min-w-0">
              <Button
                type="button"
                variant="outline"
                onClick={() => setModalFornecedor(true)}
                className="flex-1 min-w-0 justify-start gap-2 bg-white font-normal"
              >
                <Truck className="w-4 h-4 shrink-0 text-indigo-500" />
                <span className={`truncate ${form.fornecedor ? "text-slate-800" : "text-slate-400"}`}>
                  {form.fornecedor?.nome ?? "Selecionar fornecedor..."}
                </span>
              </Button>
              {form.fornecedor && (
                <Button type="button" variant="ghost" size="icon" onClick={() => atualizar({ fornecedor: null })} aria-label="Remover fornecedor">
                  <X className="w-4 h-4" />
                </Button>
              )}
            </div>
            {!form.fornecedor && <p className="text-[11px] text-slate-400">Obrigatório para enviar a ordem.</p>}
          </div>
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Previsão de entrega</span>
            <Input type="date" value={form.previsao_entrega} onChange={(e) => atualizar({ previsao_entrega: e.target.value })} className="bg-white" />
          </label>
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Frete previsto (R$)</span>
            <Input
              inputMode="decimal"
              value={form.valor_frete}
              onChange={(e) => atualizar({ valor_frete: e.target.value })}
              placeholder="0,00"
              className="bg-white"
            />
          </label>
        </div>
        <div className="grid grid-cols-1 md:grid-cols-[minmax(0,1fr)_minmax(0,2fr)] gap-3">
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Condição de pagamento</span>
            <Input
              value={form.condicao_pagamento}
              onChange={(e) => atualizar({ condicao_pagamento: e.target.value })}
              placeholder="Ex.: 28/56 dias, boleto"
              className="bg-white"
            />
          </label>
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Observações</span>
            <Textarea
              value={form.observacoes}
              onChange={(e) => atualizar({ observacoes: e.target.value })}
              className="bg-white min-h-[40px] h-10 text-sm"
            />
          </label>
        </div>
      </section>

      <section className="bg-white border border-slate-200 rounded-xl p-4 space-y-3">
        <div className="flex items-center justify-between gap-2">
          <h2 className="text-sm font-bold text-slate-700">Itens ({form.itens.length})</h2>
          <Button type="button" variant="outline" size="sm" onClick={() => setModalProduto(true)} className="gap-2 bg-white">
            <Plus className="w-4 h-4" /> Adicionar produto
          </Button>
        </div>

        {form.itens.length === 0 ? (
          <p className="p-6 text-center text-sm text-slate-400 italic border border-dashed border-slate-200 rounded-lg">
            Nenhum item. Adicione produtos do catálogo ou use o Assistente de Reposição.
          </p>
        ) : (
          <div className="space-y-2">
            {form.itens.map((i) => (
              <div
                key={i.produto_id}
                className="grid grid-cols-2 md:grid-cols-[minmax(0,3fr)_minmax(0,1fr)_minmax(0,1fr)_minmax(0,1fr)_minmax(0,1fr)_auto] gap-2 items-end p-2 rounded-lg border border-slate-100 bg-slate-50/60"
              >
                <div className="col-span-2 md:col-span-1 min-w-0">
                  <p className="text-sm font-semibold text-slate-800 truncate" title={i.nome}>
                    {i.nome}
                  </p>
                  <p className="text-[11px] text-slate-500 font-mono truncate">
                    {i.sku || "Sem SKU"} · {i.unidade_medida || "un"}
                  </p>
                  <Input
                    value={i.observacao}
                    onChange={(e) => atualizarItem(i.produto_id, { observacao: e.target.value })}
                    placeholder="Observação do item (opcional)"
                    className="bg-white h-8 text-xs mt-1"
                  />
                </div>
                <label className="space-y-1 min-w-0">
                  <span className="text-[10px] font-bold uppercase text-slate-500">Quantidade</span>
                  <Input
                    inputMode="decimal"
                    value={i.quantidade}
                    onChange={(e) => atualizarItem(i.produto_id, { quantidade: e.target.value })}
                    className="bg-white h-9"
                  />
                </label>
                <label className="space-y-1 min-w-0">
                  <span className="text-[10px] font-bold uppercase text-slate-500">Custo unit. (R$)</span>
                  <Input
                    inputMode="decimal"
                    value={i.custo}
                    onChange={(e) => atualizarItem(i.produto_id, { custo: e.target.value })}
                    className="bg-white h-9"
                  />
                </label>
                <label className="space-y-1 min-w-0">
                  <span className="text-[10px] font-bold uppercase text-slate-500">Previsão</span>
                  <Input
                    type="date"
                    value={i.previsao_entrega}
                    onChange={(e) => atualizarItem(i.produto_id, { previsao_entrega: e.target.value })}
                    className="bg-white h-9"
                  />
                </label>
                <div className="space-y-1 min-w-0">
                  <span className="text-[10px] font-bold uppercase text-slate-500">Total</span>
                  <p className="h-9 flex items-center text-sm font-semibold text-slate-800">{formatarMoeda(totalItem(i))}</p>
                </div>
                <Button
                  type="button"
                  variant="ghost"
                  size="icon"
                  onClick={() => setForm((f) => ({ ...f, itens: f.itens.filter((x) => x.produto_id !== i.produto_id) }))}
                  className="text-red-500 hover:text-red-700 hover:bg-red-50"
                  aria-label={`Remover ${i.nome}`}
                >
                  <Trash2 className="w-4 h-4" />
                </Button>
              </div>
            ))}
          </div>
        )}
      </section>

      {erros.length > 0 && (
        <div className="p-3 rounded-lg border border-red-200 bg-red-50 text-sm text-red-700 space-y-1">
          {erros.map((e) => (
            <p key={e} className="flex items-start gap-2">
              <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" /> {e}
            </p>
          ))}
        </div>
      )}

      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 bg-white border border-slate-200 rounded-xl p-4">
        <p className="text-sm text-slate-600">
          Total previsto (itens + frete): <strong className="text-lg text-slate-900">{formatarMoeda(totalPedido(form))}</strong>
        </p>
        <Button onClick={enviar} disabled={salvar.isPending || erros.length > 0 || (!alterado && !!pedido)} className="gap-2">
          {salvar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
          {pedido ? "Salvar rascunho" : "Criar rascunho"}
        </Button>
      </div>

      <FornecedorSearchModal
        isOpen={modalFornecedor}
        onClose={() => setModalFornecedor(false)}
        onSelect={(f) => atualizar({ fornecedor: { id: f.id, nome: nomeFornecedor(f) } })}
      />
      <ProdutoSearchModal
        isOpen={modalProduto}
        onClose={() => setModalProduto(false)}
        onSelect={adicionarProduto}
        titulo="Adicionar produto à ordem de compra"
      />
    </div>
  );
}
