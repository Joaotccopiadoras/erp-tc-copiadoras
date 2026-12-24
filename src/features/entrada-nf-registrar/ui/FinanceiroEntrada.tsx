import { Landmark, Plus, Receipt, Trash2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Switch } from "@/shared/components/ui/switch";
import { formatarMoeda } from "@/shared/lib/format";
import { FORMAS_PAGAMENTO } from "@/entities/documento-entrada";
import type { CategoriaFinanceira } from "../api/produtosEntrada";
import { paraCampo, type FormularioEntrada, type ParcelaForm } from "../model/formulario";

interface Props {
  form: FormularioEntrada;
  categorias: CategoriaFinanceira[];
  totalNota: number;
  totalParcelas: number;
  onChange: (parcial: Partial<FormularioEntrada>) => void;
}

const hojeIso = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
};

/** Contas a pagar da NF (fin_lancamentos), gravadas na mesma transação da entrada. */
export function FinanceiroEntrada({ form, categorias, totalNota, totalParcelas, onChange }: Props) {
  const mudarParcela = (idx: number, parcial: Partial<ParcelaForm>) =>
    onChange({ parcelas: form.parcelas.map((p, i) => (i === idx ? { ...p, ...parcial } : p)) });
  const diferenca = Math.round((totalParcelas - totalNota) * 100) / 100;

  return (
    <section className="bg-white border border-slate-200 rounded-xl p-4 space-y-3">
      <div className="flex items-center justify-between gap-2">
        <h3 className="text-sm font-bold text-emerald-800 flex items-center gap-2">
          <Landmark className="w-4 h-4" /> Financeiro (contas a pagar)
        </h3>
        <label className="flex items-center gap-2 text-sm font-semibold text-slate-700">
          <Switch checked={form.gerar_financeiro} onCheckedChange={(v) => onChange({ gerar_financeiro: v })} /> Gerar parcelas
        </label>
      </div>

      {form.gerar_financeiro && (
        <div className="space-y-3">
          <div className="grid grid-cols-1 md:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_minmax(0,1fr)] gap-3">
            <label className="space-y-1 min-w-0">
              <span className="text-[11px] font-bold uppercase text-slate-500">Forma de pagamento</span>
              <Select value={form.forma_pagamento} onValueChange={(v) => onChange({ forma_pagamento: v })}>
                <SelectTrigger className="bg-white min-w-0 [&>span]:truncate">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {FORMAS_PAGAMENTO.map((f) => (
                    <SelectItem key={f} value={f}>
                      {f}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </label>
            <label className="space-y-1 min-w-0">
              <span className="text-[11px] font-bold uppercase text-slate-500">Centro de custo</span>
              <Input value={form.centro_custo} onChange={(e) => onChange({ centro_custo: e.target.value })} className="bg-white" />
            </label>
            <label className="space-y-1 min-w-0">
              <span className="text-[11px] font-bold uppercase text-slate-500">Categoria (despesa)</span>
              <Select value={form.categoria_id || undefined} onValueChange={(v) => onChange({ categoria_id: v })}>
                <SelectTrigger className="bg-white min-w-0 [&>span]:truncate">
                  <SelectValue placeholder="Selecione..." />
                </SelectTrigger>
                <SelectContent className="max-h-64">
                  {categorias.map((c) => (
                    <SelectItem key={c.id} value={c.id}>
                      {c.nome}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </label>
          </div>

          <div className="space-y-2">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <span className="text-[11px] font-bold uppercase text-slate-500 flex items-center gap-1">
                <Receipt className="w-3 h-3" /> Parcelas ({form.parcelas.length})
              </span>
              <div className="flex gap-2">
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  className="h-7 text-xs bg-white"
                  disabled={totalNota <= 0}
                  onClick={() => onChange({ parcelas: [{ numero: "1", vencimento: hojeIso(), valor: paraCampo(totalNota) }] })}
                >
                  Parcela única com o total
                </Button>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  className="h-7 text-xs bg-white"
                  onClick={() => onChange({ parcelas: [...form.parcelas, { numero: String(form.parcelas.length + 1), vencimento: "", valor: "" }] })}
                >
                  <Plus className="w-3 h-3 mr-1" /> Parcela
                </Button>
              </div>
            </div>
            {form.parcelas.length === 0 ? (
              <p className="text-xs text-slate-500 italic p-3 border border-dashed border-slate-200 rounded-lg">
                Nenhuma parcela. Importe a nota (duplicatas do XML) ou adicione manualmente.
              </p>
            ) : (
              form.parcelas.map((p, idx) => (
                <div key={idx} className="grid grid-cols-[4rem_minmax(0,1fr)_minmax(0,1fr)_auto] gap-2 items-center">
                  <Input value={p.numero} onChange={(e) => mudarParcela(idx, { numero: e.target.value })} className="h-8 text-xs text-center bg-white" aria-label="Número da parcela" />
                  <Input type="date" value={p.vencimento} onChange={(e) => mudarParcela(idx, { vencimento: e.target.value })} className="h-8 text-xs bg-white" aria-label="Vencimento" />
                  <Input
                    inputMode="decimal"
                    value={p.valor}
                    onChange={(e) => mudarParcela(idx, { valor: e.target.value })}
                    placeholder="Valor R$"
                    className="h-8 text-xs font-semibold bg-white"
                    aria-label="Valor"
                  />
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon"
                    className="h-8 w-8 text-red-500"
                    onClick={() => onChange({ parcelas: form.parcelas.filter((_, i) => i !== idx) })}
                    aria-label="Remover parcela"
                  >
                    <Trash2 className="w-4 h-4" />
                  </Button>
                </div>
              ))
            )}
            {form.parcelas.length > 0 && diferenca !== 0 && (
              <p className="text-xs text-amber-700">
                Parcelas somam {formatarMoeda(totalParcelas)}; a nota soma {formatarMoeda(totalNota)} (diferença {formatarMoeda(diferenca)}).
              </p>
            )}
          </div>
        </div>
      )}
    </section>
  );
}
