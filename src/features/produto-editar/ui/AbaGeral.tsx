import { useQuery } from "@tanstack/react-query";
import { Loader2, Lock } from "lucide-react";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Switch } from "@/shared/components/ui/switch";
import { Textarea } from "@/shared/components/ui/textarea";
import { formatarMoeda } from "@/shared/lib/format";
import { listarSaldosProduto } from "@/entities/estoque";
import {
  CONDICOES_PRODUTO,
  formatarQtd,
  TIPOS_ITEM,
  UNIDADES_PRODUTO,
  UNIDADES_RENDIMENTO,
  type CondicaoProduto,
  type ProdutoFicha,
  type TipoItem,
} from "@/entities/produto";
import type { ProdutoFormularioState } from "../model/useProdutoFormulario";
import { Campo } from "./Campo";
import { CampoDominio } from "./CampoDominio";

const NENHUM = "__nenhum__";

interface Props {
  estado: ProdutoFormularioState;
  ficha: ProdutoFicha | null;
}

/** Identificação, classificação, preços e parâmetros; custos e saldos só leitura (ledger). */
export function AbaGeral({ estado, ficha }: Props) {
  const { form, set } = estado;
  const saldos = useQuery({
    queryKey: ["estoque", "saldos", ficha?.id],
    queryFn: () => listarSaldosProduto(ficha!.id),
    enabled: !!ficha,
  });
  const comSaldo = (saldos.data ?? []).filter((s) => s.quantidade_disponivel !== 0 || s.quantidade_reservada > 0);
  const total = comSaldo.reduce((a, s) => a + s.quantidade_disponivel, 0);
  const deixouDeSerMaquina = !!ficha?.maquina && ficha.tipo_item === "MAQUINA" && form.tipo_item !== "MAQUINA";

  return (
    <div className="space-y-6">
      <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Campo rotulo="Nome *" htmlFor="p-nome" className="sm:col-span-2 lg:col-span-4">
          <Input id="p-nome" maxLength={200} value={form.nome} onChange={(e) => set("nome", e.target.value)} placeholder="Ex.: Toner Ricoh MP 4055 preto" />
        </Campo>
        <Campo rotulo="SKU" htmlFor="p-sku">
          <Input id="p-sku" value={form.sku} onChange={(e) => set("sku", e.target.value)} className="font-mono" />
        </Campo>
        <Campo rotulo="Part number" htmlFor="p-pn">
          <Input id="p-pn" value={form.part_number} onChange={(e) => set("part_number", e.target.value)} className="font-mono" />
        </Campo>
        <Campo rotulo="EAN / GTIN" htmlFor="p-ean">
          <Input id="p-ean" inputMode="numeric" value={form.ean_gtin} onChange={(e) => set("ean_gtin", e.target.value)} className="font-mono" />
        </Campo>
        <Campo rotulo="Unidade de medida">
          <Select value={form.unidade_medida} onValueChange={(v) => set("unidade_medida", v)}>
            <SelectTrigger>
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {UNIDADES_PRODUTO.map((u) => (
                <SelectItem key={u.valor} value={u.valor}>
                  {u.rotulo}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </Campo>
      </section>

      <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Campo rotulo="Tipo de item" dica={deixouDeSerMaquina ? "Ao salvar, as especificações de máquina serão removidas." : undefined}>
          <Select value={form.tipo_item || NENHUM} onValueChange={(v) => set("tipo_item", v === NENHUM ? "" : (v as TipoItem))}>
            <SelectTrigger>
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value={NENHUM}>Não definido</SelectItem>
              {TIPOS_ITEM.map((t) => (
                <SelectItem key={t.valor} value={t.valor}>
                  {t.rotulo}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </Campo>
        <Campo rotulo="Condição">
          <Select value={form.condicao || NENHUM} onValueChange={(v) => set("condicao", v === NENHUM ? "" : (v as CondicaoProduto))}>
            <SelectTrigger>
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value={NENHUM}>Não definida</SelectItem>
              {CONDICOES_PRODUTO.map((c) => (
                <SelectItem key={c.valor} value={c.valor}>
                  {c.rotulo}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </Campo>
        <Campo rotulo="Rendimento" htmlFor="p-rend" className="sm:col-span-2">
          <div className="flex gap-2">
            <Input
              id="p-rend"
              inputMode="decimal"
              value={form.rendimento_qtd}
              onChange={(e) => set("rendimento_qtd", e.target.value)}
              placeholder="Ex.: 33.000"
              className="w-36"
            />
            <Select value={form.rendimento_unidade || NENHUM} onValueChange={(v) => set("rendimento_unidade", v === NENHUM ? "" : v)}>
              <SelectTrigger className="flex-1">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value={NENHUM}>Sem rendimento</SelectItem>
                {UNIDADES_RENDIMENTO.map((u) => (
                  <SelectItem key={u.valor} value={u.valor}>
                    {u.rotulo}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
        </Campo>
        <CampoDominio tipo="MARCA_FABRICANTE" valor={form.marca} onChange={(v) => set("marca", v)} />
        <CampoDominio tipo="CATEGORIA" valor={form.categoria} onChange={(v) => set("categoria", v)} />
        <CampoDominio tipo="FAMILIA" valor={form.familia} onChange={(v) => set("familia", v)} />
        <CampoDominio tipo="PERFIL" valor={form.perfil} onChange={(v) => set("perfil", v)} />
      </section>

      <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Campo rotulo="Custo base (R$)" htmlFor="p-custo" dica="Referência de compra; o custo médio vem das entradas.">
          <Input id="p-custo" inputMode="decimal" value={form.custo_base} onChange={(e) => set("custo_base", e.target.value)} placeholder="0,00" />
        </Campo>
        <Campo rotulo="Preço de venda (R$)" htmlFor="p-preco">
          <Input id="p-preco" inputMode="decimal" value={form.preco_venda} onChange={(e) => set("preco_venda", e.target.value)} placeholder="0,00" />
        </Campo>
        <Campo rotulo="Estoque mínimo" htmlFor="p-min">
          <Input id="p-min" inputMode="decimal" value={form.estoque_minimo} onChange={(e) => set("estoque_minimo", e.target.value)} placeholder="0" />
        </Campo>
        <Campo rotulo="Ponto de pedido" htmlFor="p-pp">
          <Input id="p-pp" inputMode="decimal" value={form.ponto_pedido} onChange={(e) => set("ponto_pedido", e.target.value)} placeholder="0" />
        </Campo>
      </section>

      <section className="flex flex-wrap gap-x-8 gap-y-3">
        <label className="flex items-center gap-2 text-sm text-slate-700 cursor-pointer">
          <Switch checked={form.ativo} onCheckedChange={(v) => set("ativo", v)} /> Cadastro ativo
        </label>
        <label className="flex items-center gap-2 text-sm text-slate-700 cursor-pointer">
          <Switch checked={form.publicar_marketplace} onCheckedChange={(v) => set("publicar_marketplace", v)} /> Publicar no marketplace
        </label>
        <label className="flex items-center gap-2 text-sm text-slate-700 cursor-pointer">
          <Switch checked={form.rastreia_serie} onCheckedChange={(v) => set("rastreia_serie", v)} /> Controla número de série
        </label>
      </section>

      <Campo rotulo="Descrição detalhada" htmlFor="p-desc">
        <Textarea id="p-desc" rows={3} maxLength={4000} value={form.descricao_longa} onChange={(e) => set("descricao_longa", e.target.value)} />
      </Campo>

      {ficha && (
        <section className="rounded-xl border border-slate-200 bg-slate-50 p-4 space-y-3">
          <h3 className="text-xs font-bold uppercase tracking-widest text-slate-500 flex items-center gap-2">
            <Lock className="w-3.5 h-3.5" /> Governado pelo estoque (somente leitura)
          </h3>
          <div className="grid gap-3 sm:grid-cols-3">
            <div>
              <p className="text-[11px] text-slate-500">Custo médio</p>
              <p className="font-bold text-slate-800">{formatarMoeda(ficha.custo_medio)}</p>
            </div>
            <div>
              <p className="text-[11px] text-slate-500">Último custo</p>
              <p className="font-bold text-slate-800">{formatarMoeda(ficha.ultimo_custo)}</p>
            </div>
            <div>
              <p className="text-[11px] text-slate-500">Saldo total</p>
              <p className={`font-bold ${total < 0 ? "text-red-600" : "text-slate-800"}`}>
                {formatarQtd(total)} {ficha.unidade_medida}
              </p>
            </div>
          </div>
          {saldos.isLoading ? (
            <Loader2 className="w-4 h-4 animate-spin text-slate-400" />
          ) : comSaldo.length === 0 ? (
            <p className="text-xs text-slate-500 italic">Sem saldo em nenhum local.</p>
          ) : (
            <div className="flex flex-wrap gap-2">
              {comSaldo.map((s) => (
                <span key={s.local_id} className="text-xs rounded-md border border-slate-200 bg-white px-2 py-1">
                  {s.local_nome}
                  {!s.ativo && " (inativo)"}:{" "}
                  <strong className={s.quantidade_disponivel < 0 ? "text-red-600" : "text-slate-800"}>{formatarQtd(s.quantidade_disponivel)}</strong>
                  {s.quantidade_reservada > 0 && <span className="text-amber-700"> · {formatarQtd(s.quantidade_reservada)} reservado</span>}
                </span>
              ))}
            </div>
          )}
          <p className="text-[11px] text-slate-500">Saldos e custos mudam só por entradas, saídas, transferências e inventário.</p>
        </section>
      )}
    </div>
  );
}
