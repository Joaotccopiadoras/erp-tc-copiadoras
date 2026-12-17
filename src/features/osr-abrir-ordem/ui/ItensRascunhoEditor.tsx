import { useState, type Dispatch, type SetStateAction } from "react";
import { Bug, Package, Plus, Recycle, Trash2, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { toast } from "@/shared/hooks/use-toast";
import { ClienteSearchModal, formatarCodigoCliente, nomeCliente, type ClienteResumo } from "@/entities/cliente";
import { ProdutoSearchModal } from "@/entities/produto";
import {
  AtivoSearchModal,
  DefeitoSearchModal,
  NumeroSerieTag,
  OPCOES_PRIMEIRO_RECOND,
  ORIGEM_CARCACA_LABEL,
  PROPRIEDADES_CARCACA,
  PROPRIEDADE_CARCACA_LABEL,
  PropriedadeCarcacaBadge,
  TIPOS_ITEM,
  TipoItemBadge,
  buscarReincidencia,
  descricaoAtivo,
  type OrigemCarcaca,
  type OsrAtivo,
  type OsrDefeito,
  type PrimeiroRecondicionamento,
} from "@/entities/osr";
import { novoItemRascunho, type ItemRascunho } from "../model/types";
import { ClienteOrigemItemCampo } from "./ClienteOrigemItemCampo";

type ModalItem =
  | { tipo: "clienteItem"; chave: string }
  | { tipo: "ativo" }
  | { tipo: "produto"; chave: string }
  | { tipo: "defeito"; chave: string }
  | null;

interface Props {
  itens: ItemRascunho[];
  setItens: Dispatch<SetStateAction<ItemRascunho[]>>;
  /** Cliente do cabeçalho (herança do cliente de origem por item). */
  clienteCabecalho: ClienteResumo | null;
  /** Prévia do prefixo do nº de série (sigla + cliente + MMAA). */
  prefixoPrevia: string;
  titulo?: string;
}

const LABEL = "text-[11px] font-bold text-slate-500 uppercase";

/** Lista editável de itens (novos ou ativos já cadastrados) com seus modais pesquisáveis. */
export function ItensRascunhoEditor({ itens, setItens, clienteCabecalho, prefixoPrevia, titulo = "Itens da OSR" }: Props) {
  const [modal, setModal] = useState<ModalItem>(null);

  const atualizarItem = (chave: string, patch: Partial<ItemRascunho>) =>
    setItens((lista) => lista.map((i) => (i.chave === chave ? { ...i, ...patch } : i)));

  const removerItem = (chave: string) => setItens((lista) => lista.filter((i) => i.chave !== chave));

  const adicionarAtivoExistente = (ativo: OsrAtivo) => {
    if (itens.some((i) => i.ativoExistente?.id === ativo.id)) {
      toast({ title: "Ativo já incluído nesta lista", variant: "destructive" });
      return;
    }
    setItens((lista) => [
      // Substitui o item inicial vazio, se ainda não foi preenchido
      ...lista.filter((i) => i.ativoExistente || i.produto || i.descricao.trim() || i.defeito),
      novoItemRascunho({
        chave: `ativo-${ativo.id}`,
        ativoExistente: ativo,
        origemCarcaca: ativo.origem_carcaca,
        propriedadeCarcaca: ativo.propriedade_carcaca,
        tipoItem: ativo.tipo_item,
        // reincidência: o servidor grava 'NÃO' de qualquer forma
        primeiroRecondicionamento: "NÃO",
        gerarNumeroSerie: !ativo.numero_serie,
      }),
    ]);
    // Quantos recondicionamentos o ativo já sofreu
    buscarReincidencia([ativo.id])
      .then((mapa) =>
        atualizarItem(`ativo-${ativo.id}`, { recondicionamentosAnteriores: mapa[ativo.id]?.recondicionamentos_concluidos ?? 0 }),
      )
      .catch(() => atualizarItem(`ativo-${ativo.id}`, { recondicionamentosAnteriores: 0 }));
  };

  return (
    <div className="space-y-3">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
        <h4 className="font-bold text-slate-700 text-sm">
          {titulo} ({itens.length})
        </h4>
        <div className="grid grid-cols-2 sm:flex gap-2">
          <Button size="sm" variant="outline" onClick={() => setModal({ tipo: "ativo" })} className="gap-1">
            <Recycle className="w-4 h-4" /> Ativo já cadastrado
          </Button>
          <Button
            size="sm"
            onClick={() => setItens((l) => [...l, novoItemRascunho()])}
            className="gap-1 bg-emerald-600 hover:bg-emerald-700 text-white"
          >
            <Plus className="w-4 h-4" /> Novo item
          </Button>
        </div>
      </div>

      <p className="text-[11px] text-slate-500 break-words">
        Nº de série gerado ao salvar: <span className="font-mono font-bold" title="Iniciais da empresa (padrão TC)">[EMPRESA]</span>
        <span className="font-mono">[OR|CO]</span>
        <span className="font-mono font-bold">{prefixoPrevia}</span>
        <span className="font-mono">[seq]</span> — 16 caracteres; o código do cliente vem do cliente de origem de cada
        item.
      </p>

      {itens.length === 0 && (
        <p className="text-center text-sm text-slate-400 border border-dashed rounded-lg p-6">Adicione ao menos um item.</p>
      )}

      {itens.map((item, idx) => (
        <div key={item.chave} className="border border-slate-200 rounded-xl p-3 sm:p-4 space-y-3 bg-slate-50/50">
          <div className="flex items-center justify-between">
            <span className="text-xs font-black text-slate-500 uppercase">
              Item {idx + 1}
              {item.ativoExistente && <span className="ml-2 text-amber-600">· retorno de ativo</span>}
            </span>
            <Button variant="ghost" size="icon" onClick={() => removerItem(item.chave)} className="h-7 w-7 text-red-400">
              <Trash2 className="w-4 h-4" />
            </Button>
          </div>

          {item.ativoExistente ? (
            <div className="flex flex-wrap items-center gap-2 sm:gap-3 bg-white border rounded-lg p-3 text-sm">
              <span className="font-bold text-slate-800">{descricaoAtivo(item.ativoExistente)}</span>
              <TipoItemBadge tipo={item.ativoExistente.tipo_item} />
              <PropriedadeCarcacaBadge propriedade={item.ativoExistente.propriedade_carcaca} />
              <NumeroSerieTag numero={item.ativoExistente.numero_serie} />
              <span className="text-xs text-slate-500">
                Carcaça {ORIGEM_CARCACA_LABEL[item.ativoExistente.origem_carcaca]} · Cliente{" "}
                {item.ativoExistente.cliente
                  ? `${formatarCodigoCliente(item.ativoExistente.cliente.codigo_sequencial)} ${nomeCliente(item.ativoExistente.cliente)}`
                  : "Interno / TC (0000)"}
              </span>
            </div>
          ) : (
            <div className="grid grid-cols-1 md:grid-cols-6 gap-3">
              <div className="space-y-1 md:col-span-3">
                <label className={LABEL}>Suprimento / peça *</label>
                {item.produto ? (
                  <div className="flex gap-2">
                    <Button
                      variant="outline"
                      onClick={() => setModal({ tipo: "produto", chave: item.chave })}
                      className="flex-1 justify-start gap-2 bg-white overflow-hidden"
                    >
                      <Package className="w-4 h-4 text-emerald-600 shrink-0" />
                      <span className="truncate">{item.produto.nome}</span>
                    </Button>
                    <Button variant="ghost" size="icon" onClick={() => atualizarItem(item.chave, { produto: null })}>
                      <X className="w-4 h-4" />
                    </Button>
                  </div>
                ) : (
                  <div className="flex gap-2">
                    <Input
                      value={item.descricao}
                      onChange={(e) => atualizarItem(item.chave, { descricao: e.target.value })}
                      placeholder="Descrição livre ou busque no catálogo"
                      className="bg-white"
                    />
                    <Button
                      variant="outline"
                      size="icon"
                      onClick={() => setModal({ tipo: "produto", chave: item.chave })}
                      title="Buscar no catálogo"
                    >
                      <Package className="w-4 h-4" />
                    </Button>
                  </div>
                )}
              </div>

              <div className="space-y-1">
                <label className={LABEL}>Origem da carcaça *</label>
                <div className="flex bg-white border rounded-md p-0.5">
                  {(["OR", "CO"] as OrigemCarcaca[]).map((o) => (
                    <button
                      key={o}
                      type="button"
                      onClick={() => atualizarItem(item.chave, { origemCarcaca: o })}
                      title={ORIGEM_CARCACA_LABEL[o]}
                      className={`flex-1 text-xs font-bold py-1.5 rounded ${
                        item.origemCarcaca === o ? "bg-amber-500 text-white" : "text-slate-500"
                      }`}
                    >
                      {o} · {ORIGEM_CARCACA_LABEL[o]}
                    </button>
                  ))}
                </div>
              </div>

              <div className="space-y-1">
                <label className={LABEL}>Nº série original</label>
                <Input
                  value={item.numeroSerieOriginal}
                  onChange={(e) => atualizarItem(item.chave, { numeroSerieOriginal: e.target.value })}
                  className="bg-white font-mono"
                />
              </div>

              <div className="space-y-1">
                <label className={LABEL}>Patrimônio</label>
                <Input
                  value={item.patrimonio}
                  onChange={(e) => atualizarItem(item.chave, { patrimonio: e.target.value })}
                  className="bg-white"
                />
              </div>

              <div className="space-y-1">
                <label className={LABEL}>Tipo do item *</label>
                <div className="flex bg-white border rounded-md p-0.5">
                  {TIPOS_ITEM.map((t) => (
                    <button
                      key={t}
                      type="button"
                      onClick={() => atualizarItem(item.chave, { tipoItem: t })}
                      className={`flex-1 text-xs font-bold py-1.5 rounded ${
                        item.tipoItem === t ? "bg-sky-600 text-white" : "text-slate-500"
                      }`}
                    >
                      {t}
                    </button>
                  ))}
                </div>
              </div>

              <div className="space-y-1">
                <label className={LABEL} title="Dono da carcaça, independente do cliente de origem">
                  Propriedade *
                </label>
                <div className="flex bg-white border rounded-md p-0.5">
                  {PROPRIEDADES_CARCACA.map((p) => (
                    <button
                      key={p}
                      type="button"
                      onClick={() => atualizarItem(item.chave, { propriedadeCarcaca: p })}
                      title={`Carcaça ${PROPRIEDADE_CARCACA_LABEL[p].toLowerCase()}`}
                      className={`flex-1 text-xs font-bold py-1.5 rounded ${
                        item.propriedadeCarcaca === p ? "bg-slate-700 text-white" : "text-slate-500"
                      }`}
                    >
                      {p === "EMPRESA" ? "Empresa" : "Cliente"}
                    </button>
                  ))}
                </div>
              </div>

              <div className="space-y-1 md:col-span-2">
                <label className={LABEL}>Cliente de origem do item</label>
                <ClienteOrigemItemCampo
                  valor={item.clienteOrigem}
                  clienteCabecalho={clienteCabecalho}
                  onBuscar={() => setModal({ tipo: "clienteItem", chave: item.chave })}
                  onChange={(clienteOrigem) => atualizarItem(item.chave, { clienteOrigem })}
                />
              </div>

              <div className="space-y-1 md:col-span-2">
                <label className={LABEL}>Primeiro recondicionamento? *</label>
                <div className="flex bg-white border rounded-md p-0.5">
                  {OPCOES_PRIMEIRO_RECOND.map((op: PrimeiroRecondicionamento) => (
                    <button
                      key={op}
                      type="button"
                      onClick={() => atualizarItem(item.chave, { primeiroRecondicionamento: op })}
                      className={`flex-1 text-xs font-bold py-1.5 rounded ${
                        item.primeiroRecondicionamento === op ? "bg-emerald-600 text-white" : "text-slate-500"
                      }`}
                    >
                      {op}
                    </button>
                  ))}
                </div>
              </div>
            </div>
          )}

          {item.ativoExistente && (
            <div className="flex flex-wrap items-center gap-3 text-xs">
              <span className="font-bold text-slate-500 uppercase text-[11px]">Primeiro recondicionamento?</span>
              <span
                className="px-3 py-1 rounded-md border bg-slate-100 text-slate-400 font-bold cursor-not-allowed"
                title="Ativo reincidente: o sistema grava NÃO automaticamente"
              >
                NÃO
              </span>
              <span className="text-amber-700 font-semibold">
                {item.recondicionamentosAnteriores === null
                  ? "Consultando histórico..."
                  : `Ativo reincidente: já sofreu ${item.recondicionamentosAnteriores} recondicionamento(s).`}
              </span>
            </div>
          )}

          <div className="grid grid-cols-1 md:grid-cols-6 gap-3 items-end">
            <div className="space-y-1 md:col-span-2">
              <label className={LABEL}>Defeito (catálogo)</label>
              <div className="flex gap-2">
                <Button
                  variant="outline"
                  onClick={() => setModal({ tipo: "defeito", chave: item.chave })}
                  className="flex-1 justify-start gap-2 bg-white font-normal overflow-hidden"
                >
                  <Bug className="w-4 h-4 text-purple-500 shrink-0" />
                  <span className={`truncate ${item.defeito ? "" : "text-slate-400"}`}>
                    {item.defeito?.descricao ?? "Selecionar defeito"}
                  </span>
                </Button>
                {item.defeito && (
                  <Button variant="ghost" size="icon" onClick={() => atualizarItem(item.chave, { defeito: null })}>
                    <X className="w-4 h-4" />
                  </Button>
                )}
              </div>
            </div>
            <div className="space-y-1 md:col-span-3">
              <label className={LABEL}>Defeito relatado</label>
              <Input
                value={item.defeitoRelatado}
                onChange={(e) => atualizarItem(item.chave, { defeitoRelatado: e.target.value })}
                placeholder="O que foi observado / relatado"
                className="bg-white"
              />
            </div>
            <label
              className={`flex items-center gap-2 text-xs font-semibold pb-2 ${
                item.ativoExistente?.numero_serie ? "text-slate-300" : "text-indigo-700"
              }`}
            >
              <input
                type="checkbox"
                checked={item.gerarNumeroSerie && !item.ativoExistente?.numero_serie}
                disabled={!!item.ativoExistente?.numero_serie}
                onChange={(e) => atualizarItem(item.chave, { gerarNumeroSerie: e.target.checked })}
                className="w-4 h-4 accent-indigo-600"
              />
              Gerar nº de série
            </label>
          </div>
        </div>
      ))}

      {/* Modais pesquisáveis paginados (15 por página) */}
      <ClienteSearchModal
        isOpen={modal?.tipo === "clienteItem"}
        onClose={() => setModal(null)}
        onSelect={(c) =>
          modal?.tipo === "clienteItem" && atualizarItem(modal.chave, { clienteOrigem: { modo: "cliente", cliente: c } })
        }
      />
      <AtivoSearchModal isOpen={modal?.tipo === "ativo"} onClose={() => setModal(null)} onSelect={adicionarAtivoExistente} />
      <ProdutoSearchModal
        isOpen={modal?.tipo === "produto"}
        onClose={() => setModal(null)}
        onSelect={(p) => modal?.tipo === "produto" && atualizarItem(modal.chave, { produto: p, descricao: "" })}
      />
      <DefeitoSearchModal
        isOpen={modal?.tipo === "defeito"}
        onClose={() => setModal(null)}
        onSelect={(d: OsrDefeito) => modal?.tipo === "defeito" && atualizarItem(modal.chave, { defeito: d })}
      />
    </div>
  );
}
