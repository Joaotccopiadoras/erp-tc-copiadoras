import { useMemo, useState } from "react";
import {
  Building2,
  ClipboardList,
  HardHat,
  Loader2,
  Package,
  Plus,
  Recycle,
  Save,
  Trash2,
  Bug,
  X,
} from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { ClienteSearchModal, formatarCodigoCliente, nomeCliente, type ClienteResumo } from "@/entities/cliente";
import { TecnicoSearchModal, type Tecnico } from "@/entities/tecnico";
import { ProdutoSearchModal, type ProdutoResumo } from "@/entities/produto";
import { dataRequisicao, type RequisicaoDemanda } from "@/entities/requisicao";
import {
  AtivoSearchModal,
  DefeitoSearchModal,
  NumeroSerieTag,
  OPCOES_PRIMEIRO_RECOND,
  ORIGEM_CARCACA_LABEL,
  OSR_PRIORIDADES,
  TIPOS_ITEM,
  TipoItemBadge,
  buscarReincidencia,
  descricaoAtivo,
  formatarNumeroOsr,
  type OrigemCarcaca,
  type PrimeiroRecondicionamento,
  type OsrAtivo,
  type OsrDefeito,
  type OsrPrioridade,
} from "@/entities/osr";
import { formatarData } from "@/shared/lib/format";
import { MAX_ITENS_REQUISICAO, novoItemRascunho, type ItemRascunho } from "../model/types";
import { ClienteOrigemItemCampo } from "./ClienteOrigemItemCampo";
import { useAbrirOsr, validarAbertura } from "../model/useAbrirOsr";

type ModalAlvo =
  | { tipo: "cliente" }
  | { tipo: "clienteItem"; chave: string }
  | { tipo: "tecnico" }
  | { tipo: "ativo" }
  | { tipo: "produto"; chave: string }
  | { tipo: "defeito"; chave: string }
  | null;

interface Props {
  /** Demanda de origem (Logística > Requisições). */
  requisicao?: RequisicaoDemanda | null;
  onCancelar: () => void;
  onCriada: (ordemId: string) => void;
}

function itensDaRequisicao(req: RequisicaoDemanda): ItemRascunho[] {
  const qtd = Math.min(Math.max(1, Math.floor(Number(req.quantidade) || 1)), MAX_ITENS_REQUISICAO);
  const produto: ProdutoResumo | null = req.produto
    ? { id: req.produto.id, nome: req.produto.nome, sku: req.produto.sku, fabricante: null, modelo: null, categoria: null }
    : null;
  return Array.from({ length: qtd }, () =>
    novoItemRascunho({ produto, descricao: produto ? "" : req.produto_texto ?? "" }),
  );
}

function prioridadeInicial(req?: RequisicaoDemanda | null): OsrPrioridade {
  return OSR_PRIORIDADES.includes(req?.prioridade as OsrPrioridade) ? (req!.prioridade as OsrPrioridade) : "Normal";
}

export function AbrirOsrForm({ requisicao, onCancelar, onCriada }: Props) {
  const [cliente, setCliente] = useState<ClienteResumo | null>(null);
  const [tecnico, setTecnico] = useState<Tecnico | null>(null);
  const [prioridade, setPrioridade] = useState<OsrPrioridade>(prioridadeInicial(requisicao));
  const [observacoes, setObservacoes] = useState("");
  const [itens, setItens] = useState<ItemRascunho[]>(() =>
    requisicao ? itensDaRequisicao(requisicao) : [novoItemRascunho()],
  );
  const [modal, setModal] = useState<ModalAlvo>(null);
  const abrir = useAbrirOsr();

  const prefixoPrevia = useMemo(() => {
    const mmaa = new Intl.DateTimeFormat("pt-BR", { month: "2-digit", year: "2-digit", timeZone: "America/Belem" })
      .format(new Date())
      .replace("/", "");
    return `${tecnico?.sigla_tecnico ?? "??"}${formatarCodigoCliente(cliente?.codigo_sequencial)}${mmaa}`;
  }, [tecnico, cliente]);

  const atualizarItem = (chave: string, patch: Partial<ItemRascunho>) =>
    setItens((lista) => lista.map((i) => (i.chave === chave ? { ...i, ...patch } : i)));

  const removerItem = (chave: string) => setItens((lista) => lista.filter((i) => i.chave !== chave));

  const adicionarAtivoExistente = (ativo: OsrAtivo) => {
    if (itens.some((i) => i.ativoExistente?.id === ativo.id)) {
      toast({ title: "Ativo já incluído nesta OSR", variant: "destructive" });
      return;
    }
    setItens((lista) => [
      // Substitui o item inicial vazio, se ainda não foi preenchido
      ...lista.filter((i) => i.ativoExistente || i.produto || i.descricao.trim() || i.defeito),
      novoItemRascunho({
        chave: `ativo-${ativo.id}`,
        ativoExistente: ativo,
        origemCarcaca: ativo.origem_carcaca,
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

  const salvar = () => {
    const input = {
      clienteId: cliente?.id ?? null,
      tecnicoId: tecnico?.id ?? null,
      prioridade,
      observacoes,
      requisicaoId: requisicao?.id ?? null,
      itens,
    };
    const erro = validarAbertura(input, !!tecnico?.sigla_tecnico);
    if (erro) {
      toast({ title: "Atenção", description: erro, variant: "destructive" });
      return;
    }
    abrir.mutate(input, {
      onSuccess: (criada) => {
        toast({
          title: `${formatarNumeroOsr(criada.numero_osr)} aberta`,
          description: requisicao ? "Requisição encaminhada ao recondicionamento." : undefined,
        });
        onCriada(criada.id);
      },
      onError: (e) => toast({ title: "Erro ao abrir OSR", description: mensagemErro(e), variant: "destructive" }),
    });
  };

  return (
    <div className="bg-white rounded-xl border shadow-sm overflow-hidden animate-in fade-in duration-200">
      <div className="p-4 border-b bg-slate-50 flex items-center justify-between">
        <h3 className="font-bold text-slate-700 flex items-center gap-2">
          <Recycle className="w-4 h-4 text-emerald-600" /> Nova Ordem de Serviço de Recondicionamento
        </h3>
        <Button variant="ghost" size="icon" onClick={onCancelar} className="text-slate-400">
          <X className="w-4 h-4" />
        </Button>
      </div>

      <div className="p-6 space-y-6">
        {requisicao && (
          <div className="flex items-start gap-3 bg-indigo-50 border border-indigo-200 rounded-lg p-3 text-sm">
            <ClipboardList className="w-5 h-5 text-indigo-600 shrink-0 mt-0.5" />
            <div>
              <p className="font-bold text-indigo-900">
                Demanda da requisição: {requisicao.produto_texto} (x{requisicao.quantidade})
              </p>
              <p className="text-xs text-indigo-700">
                {requisicao.colaborador_nome} · {requisicao.setor_solicitante} · {formatarData(dataRequisicao(requisicao))}
              </p>
            </div>
          </div>
        )}

        {/* Cabeçalho da OSR */}
        <div className="grid grid-cols-1 md:grid-cols-4 gap-4">
          <div className="space-y-2 md:col-span-2">
            <label className="text-xs font-bold text-slate-500 uppercase">Cliente de origem</label>
            <div className="flex gap-2">
              <Button
                variant="outline"
                onClick={() => setModal({ tipo: "cliente" })}
                className="flex-1 justify-start gap-2 font-normal bg-white overflow-hidden"
              >
                <Building2 className="w-4 h-4 text-slate-400 shrink-0" />
                {cliente ? (
                  <span className="truncate">
                    <span className="font-mono font-bold mr-2">{formatarCodigoCliente(cliente.codigo_sequencial)}</span>
                    {nomeCliente(cliente)}
                  </span>
                ) : (
                  <span className="text-slate-400">Estoque próprio (código 0000) — clique para escolher</span>
                )}
              </Button>
              {cliente && (
                <Button variant="ghost" size="icon" onClick={() => setCliente(null)} title="Limpar cliente">
                  <X className="w-4 h-4" />
                </Button>
              )}
            </div>
          </div>

          <div className="space-y-2">
            <label className="text-xs font-bold text-slate-500 uppercase">Técnico responsável *</label>
            <Button
              variant="outline"
              onClick={() => setModal({ tipo: "tecnico" })}
              className="w-full justify-start gap-2 font-normal bg-white overflow-hidden"
            >
              <HardHat className="w-4 h-4 text-slate-400 shrink-0" />
              {tecnico ? (
                <span className="truncate">
                  <span className={`font-mono font-bold mr-2 ${tecnico.sigla_tecnico ? "" : "text-amber-600"}`}>
                    {tecnico.sigla_tecnico ?? "??"}
                  </span>
                  {tecnico.nome}
                </span>
              ) : (
                <span className="text-slate-400">Selecionar técnico</span>
              )}
            </Button>
          </div>

          <div className="space-y-2">
            <label className="text-xs font-bold text-slate-500 uppercase">Prioridade</label>
            <Select value={prioridade} onValueChange={(v) => setPrioridade(v as OsrPrioridade)}>
              <SelectTrigger className="bg-white">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {OSR_PRIORIDADES.map((p) => (
                  <SelectItem key={p} value={p}>
                    {p}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>

          <div className="space-y-2 md:col-span-4">
            <label className="text-xs font-bold text-slate-500 uppercase">Observações</label>
            <Textarea
              value={observacoes}
              onChange={(e) => setObservacoes(e.target.value)}
              className="bg-white min-h-[56px]"
              placeholder="Informações gerais da OSR..."
            />
          </div>
        </div>

        {/* Itens */}
        <div className="space-y-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h4 className="font-bold text-slate-700 text-sm">Itens da OSR ({itens.length})</h4>
            <div className="flex gap-2">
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

          <p className="text-[11px] text-slate-500">
            Nº de série gerado ao salvar: <span className="font-mono font-bold" title="Iniciais da empresa (padrão TC)">[EMPRESA]</span>
            <span className="font-mono">[OR|CO]</span>
            <span className="font-mono font-bold">{prefixoPrevia}</span>
            <span className="font-mono">[seq]</span> — 16 caracteres; o código do cliente vem do cliente de origem de
            cada item.
          </p>

          {itens.length === 0 && (
            <p className="text-center text-sm text-slate-400 border border-dashed rounded-lg p-6">
              Adicione ao menos um item.
            </p>
          )}

          {itens.map((item, idx) => (
            <div key={item.chave} className="border border-slate-200 rounded-xl p-4 space-y-3 bg-slate-50/50">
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
                <div className="flex flex-wrap items-center gap-3 bg-white border rounded-lg p-3 text-sm">
                  <span className="font-bold text-slate-800">{descricaoAtivo(item.ativoExistente)}</span>
                  <TipoItemBadge tipo={item.ativoExistente.tipo_item} />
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
                    <label className="text-[11px] font-bold text-slate-500 uppercase">Suprimento / peça *</label>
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
                    <label className="text-[11px] font-bold text-slate-500 uppercase">Origem da carcaça *</label>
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
                    <label className="text-[11px] font-bold text-slate-500 uppercase">Nº série original</label>
                    <Input
                      value={item.numeroSerieOriginal}
                      onChange={(e) => atualizarItem(item.chave, { numeroSerieOriginal: e.target.value })}
                      className="bg-white font-mono"
                    />
                  </div>

                  <div className="space-y-1">
                    <label className="text-[11px] font-bold text-slate-500 uppercase">Patrimônio</label>
                    <Input
                      value={item.patrimonio}
                      onChange={(e) => atualizarItem(item.chave, { patrimonio: e.target.value })}
                      className="bg-white"
                    />
                  </div>

                  <div className="space-y-1">
                    <label className="text-[11px] font-bold text-slate-500 uppercase">Tipo do item *</label>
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

                  <div className="space-y-1 md:col-span-3">
                    <label className="text-[11px] font-bold text-slate-500 uppercase">Cliente de origem do item</label>
                    <ClienteOrigemItemCampo
                      valor={item.clienteOrigem}
                      clienteCabecalho={cliente}
                      onBuscar={() => setModal({ tipo: "clienteItem", chave: item.chave })}
                      onChange={(clienteOrigem) => atualizarItem(item.chave, { clienteOrigem })}
                    />
                  </div>

                  <div className="space-y-1 md:col-span-2">
                    <label className="text-[11px] font-bold text-slate-500 uppercase">Primeiro recondicionamento? *</label>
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
                  <label className="text-[11px] font-bold text-slate-500 uppercase">Defeito (catálogo)</label>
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
                  <label className="text-[11px] font-bold text-slate-500 uppercase">Defeito relatado</label>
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
        </div>

        <div className="flex justify-end gap-2 pt-4 border-t">
          <Button variant="outline" onClick={onCancelar} disabled={abrir.isPending}>
            Cancelar
          </Button>
          <Button onClick={salvar} disabled={abrir.isPending} className="bg-emerald-600 hover:bg-emerald-700 text-white gap-2">
            {abrir.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
            Abrir OSR
          </Button>
        </div>
      </div>

      {/* Modais pesquisáveis paginados (15 por página) */}
      <ClienteSearchModal
        isOpen={modal?.tipo === "cliente"}
        onClose={() => setModal(null)}
        onSelect={setCliente}
      />
      <ClienteSearchModal
        isOpen={modal?.tipo === "clienteItem"}
        onClose={() => setModal(null)}
        onSelect={(c) =>
          modal?.tipo === "clienteItem" && atualizarItem(modal.chave, { clienteOrigem: { modo: "cliente", cliente: c } })
        }
      />
      <TecnicoSearchModal
        isOpen={modal?.tipo === "tecnico"}
        onClose={() => setModal(null)}
        onSelect={(t) => {
          setTecnico(t);
          if (!t.sigla_tecnico) {
            toast({
              title: "Técnico sem sigla",
              description: "Cadastre a sigla em Configurações > Quadro Operacional (RH) para gerar nº de série.",
            });
          }
        }}
      />
      <AtivoSearchModal
        isOpen={modal?.tipo === "ativo"}
        onClose={() => setModal(null)}
        onSelect={adicionarAtivoExistente}
      />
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
