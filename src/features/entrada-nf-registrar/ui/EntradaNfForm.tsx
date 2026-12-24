import { useCallback, useEffect, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import {
  AlertTriangle,
  Bot,
  Calculator,
  Eraser,
  FileText,
  Loader2,
  MapPin,
  Plus,
  Save,
  ShoppingCart,
  Truck,
  UserPlus,
  X,
} from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Textarea } from "@/shared/components/ui/textarea";
import {
  AlertDialog,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/shared/components/ui/alert-dialog";
import { toast } from "@/shared/hooks/use-toast";
import { formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { MODALIDADES_FRETE, ehErroExcedente, freteComCte, type ResultadoEntradaNf } from "@/entities/documento-entrada";
import { FornecedorSearchModal, buscarFornecedorPorDocumento, criarFornecedorRapido, nomeFornecedor } from "@/entities/fornecedor";
import { listarLocaisAtivos } from "@/entities/local-estoque";
import { PedidoCompraSearchModal, carregarPedidoCompra, formatarNumeroPedido, pedidoRecebeNf } from "@/entities/pedido-compra";
import { ProdutoSearchModal, type ProdutoCatalogo } from "@/entities/produto";
import { lerDocumento } from "../api/leituraDocumento";
import { carregarProdutosEntrada, listarCategoriasDespesa, vincularPorCodigos } from "../api/produtosEntrada";
import {
  aplicarDocumentoLido,
  casarComPedido,
  formularioVazio,
  itensPendentesDoPedido,
  novoItem,
  paraCampo,
  paraPayload,
  pedidoParaVinculo,
  quantidadeItem,
  totaisEntrada,
  validarEntrada,
  type FormularioEntrada,
  type ItemEntradaForm,
} from "../model/formulario";
import { useRegistrarEntrada } from "../model/useRegistrarEntrada";
import { FinanceiroEntrada } from "./FinanceiroEntrada";
import { ItensEntrada } from "./ItensEntrada";
import { ResultadoEntradaDialog } from "./ResultadoEntradaDialog";
import { SeriesDialog } from "./SeriesDialog";

const CHAVE_RASCUNHO = "entrada_nf_rascunho_v2";

function rascunhoSalvo(): FormularioEntrada | null {
  try {
    const bruto = sessionStorage.getItem(CHAVE_RASCUNHO);
    return bruto ? { ...formularioVazio(), ...(JSON.parse(bruto) as FormularioEntrada) } : null;
  } catch {
    return null;
  }
}

interface Props {
  /** ?pedido=<id>: recebe esta ordem de compra (substitui o rascunho em andamento). */
  pedidoInicialId?: string | null;
  onVerHistorico?: () => void;
}

type ModalProduto = { modo: "adicionar" } | { modo: "vincular"; uid: string } | null;
type ModalFornecedor = "fornecedor" | "transportadora" | null;

/**
 * Entrada de NF: XML (leitura local) ou PDF/imagem (IA), vínculo com ordem de
 * compra, lançamento manual e gravação atômica em fn_log_entrada_nf_registrar.
 */
export function EntradaNfForm({ pedidoInicialId, onVerHistorico }: Props) {
  const [form, setForm] = useState<FormularioEntrada>(() => (pedidoInicialId ? null : rascunhoSalvo()) ?? formularioVazio());
  const [lendo, setLendo] = useState(false);
  const [vinculandoPedido, setVinculandoPedido] = useState(false);
  const [modalProduto, setModalProduto] = useState<ModalProduto>(null);
  const [modalFornecedor, setModalFornecedor] = useState<ModalFornecedor>(null);
  const [modalPedido, setModalPedido] = useState(false);
  const [seriesUid, setSeriesUid] = useState<string | null>(null);
  const [tentouSalvar, setTentouSalvar] = useState(false);
  const [excedente, setExcedente] = useState<string | null>(null);
  const [resultado, setResultado] = useState<ResultadoEntradaNf | null>(null);
  const arquivoRef = useRef<HTMLInputElement>(null);
  const registrar = useRegistrarEntrada();

  const locais = useQuery({ queryKey: ["estoque", "locais-ativos"], queryFn: listarLocaisAtivos });
  const categorias = useQuery({ queryKey: ["financeiro", "categorias-despesa"], queryFn: listarCategoriasDespesa });

  const atualizar = useCallback((parcial: Partial<FormularioEntrada>) => setForm((f) => ({ ...f, ...parcial })), []);
  const alterarItem = (uid: string, parcial: Partial<ItemEntradaForm>) =>
    setForm((f) => ({ ...f, itens: f.itens.map((i) => (i.uid === uid ? { ...i, ...parcial } : i)) }));

  // Rascunho na sessão (sobrevive a trocar de tela e voltar)
  useEffect(() => {
    try {
      sessionStorage.setItem(CHAVE_RASCUNHO, JSON.stringify(form));
    } catch {
      /* sessão cheia ou indisponível: segue sem rascunho */
    }
  }, [form]);

  // Local padrão de entrada (2º Andar) e categoria de compra
  useEffect(() => {
    const padrao = locais.data?.find((l) => l.padrao_entrada) ?? locais.data?.[0];
    if (padrao) setForm((f) => (f.local_id && locais.data?.some((l) => l.id === f.local_id) ? f : { ...f, local_id: padrao.id }));
  }, [locais.data]);
  useEffect(() => {
    const cat = categorias.data?.find((c) => /compra|revenda|mercadoria/i.test(c.nome));
    if (cat) setForm((f) => (f.categoria_id ? f : { ...f, categoria_id: cat.id }));
  }, [categorias.data]);

  // Formulário atual para validações fora do setState
  const formRef = useRef(form);
  useEffect(() => {
    formRef.current = form;
  }, [form]);

  /** Liga a ordem de compra: itens pendentes (nota vazia) ou casa com as linhas existentes. */
  const vincularPedido = useCallback(async (pedidoId: string) => {
    setVinculandoPedido(true);
    try {
      const p = await carregarPedidoCompra(pedidoId);
      if (!pedidoRecebeNf(p.status)) throw new Error(`${formatarNumeroPedido(p.numero_pedido)} não está enviada nem recebida em parte.`);
      const atual = formRef.current.fornecedor;
      if (atual.id && p.fornecedor_id && atual.id !== p.fornecedor_id) {
        throw new Error(`${formatarNumeroPedido(p.numero_pedido)} é de ${p.fornecedor_nome}; a nota está com ${atual.nome}.`);
      }
      const vinc = pedidoParaVinculo(p);
      const produtos = await carregarProdutosEntrada(p.itens.map((i) => i.produto_id));
      setForm((f) => {
        const itens = f.itens.length === 0 ? itensPendentesDoPedido(p, produtos) : casarComPedido(f.itens, vinc);
        return {
          ...f,
          pedido: vinc,
          fornecedor: f.fornecedor.id
            ? f.fornecedor
            : p.fornecedor_id
              ? { id: p.fornecedor_id, nome: p.fornecedor_nome ?? f.fornecedor.nome, documento: f.fornecedor.documento }
              : f.fornecedor,
          itens,
        };
      });
    } catch (e) {
      toast({ title: "Não foi possível carregar a ordem de compra", description: mensagemErro(e), variant: "destructive" });
    } finally {
      setVinculandoPedido(false);
    }
  }, []);

  // Atalho "Receber NF deste pedido"
  const pedidoInicialAplicado = useRef(false);
  useEffect(() => {
    if (!pedidoInicialId || pedidoInicialAplicado.current) return;
    pedidoInicialAplicado.current = true;
    void vincularPedido(pedidoInicialId);
  }, [pedidoInicialId, vincularPedido]);

  const desvincularPedido = () => setForm((f) => ({ ...f, pedido: null, itens: casarComPedido(f.itens, null) }));

  const importarArquivo = async (arquivo: File) => {
    setLendo(true);
    try {
      const doc = await lerDocumento(arquivo);
      const codigos = doc.itens.flatMap((i) => [i.codigo, i.ean]).filter((c): c is string => !!c);
      const [vinculos, fornecedor, transportadora] = await Promise.all([
        vincularPorCodigos(codigos),
        doc.emitente.documento ? buscarFornecedorPorDocumento(doc.emitente.documento) : Promise.resolve(null),
        doc.transportadora?.documento ? buscarFornecedorPorDocumento(doc.transportadora.documento) : Promise.resolve(null),
      ]);
      setForm((f) => {
        const novo = aplicarDocumentoLido(f, doc, vinculos, fornecedor ? { id: fornecedor.id, nome: nomeFornecedor(fornecedor) } : null);
        return transportadora ? { ...novo, transportadora: { id: transportadora.id, nome: nomeFornecedor(transportadora) } } : novo;
      });
      const semVinculo = doc.itens.length - doc.itens.filter((i) => [i.codigo, i.ean].some((c) => c && vinculos.has(c.toLowerCase()))).length;
      toast({
        title: doc.origem === "XML" ? "XML da NF-e lido" : "Documento lido pela IA",
        description: `${doc.itens.length} item(ns)${semVinculo ? `, ${semVinculo} para vincular ao catálogo` : ", todos vinculados"}.${
          fornecedor ? "" : " Fornecedor não cadastrado: cadastre ou escolha."
        }`,
      });
    } catch (e) {
      toast({ title: "Não foi possível ler o documento", description: mensagemErro(e), variant: "destructive" });
    } finally {
      setLendo(false);
      if (arquivoRef.current) arquivoRef.current.value = "";
    }
  };

  const cadastrarFornecedorDaNota = async () => {
    try {
      const f = await criarFornecedorRapido({ razao_social: form.fornecedor.nome, cnpj_cpf: form.fornecedor.documento ?? undefined });
      atualizar({ fornecedor: { id: f.id, nome: nomeFornecedor(f), documento: f.cnpj_cpf } });
      toast({ title: "Fornecedor cadastrado", description: nomeFornecedor(f) });
    } catch (e) {
      toast({ title: "Não foi possível cadastrar o fornecedor", description: mensagemErro(e), variant: "destructive" });
    }
  };

  const escolherProduto = async (p: ProdutoCatalogo) => {
    const alvo = modalProduto;
    try {
      const produto = (await carregarProdutosEntrada([p.id])).get(p.id);
      if (!produto) throw new Error("Produto não encontrado.");
      setForm((f) => {
        const itens =
          alvo?.modo === "vincular"
            ? f.itens.map((i) =>
                i.uid === alvo.uid
                  ? {
                      ...i,
                      produto,
                      vinculo: "MANUAL" as const,
                      fator: paraCampo(produto.fator_conversao) || "1",
                      pedidoItem: null,
                      series: [],
                      // Vínculo manual de item da nota: aprende o código do fornecedor
                      gravar_codigo: !!i.codigo_fornecedor.trim(),
                    }
                  : i,
              )
            : [...f.itens, novoItem(produto)];
        return { ...f, itens: casarComPedido(itens, f.pedido) };
      });
    } catch (e) {
      toast({ title: "Erro ao carregar o produto", description: mensagemErro(e), variant: "destructive" });
    }
  };

  const limpar = () => {
    sessionStorage.removeItem(CHAVE_RASCUNHO);
    const vazio = formularioVazio();
    setForm({ ...vazio, local_id: form.local_id, categoria_id: form.categoria_id });
    setTentouSalvar(false);
  };

  const erros = validarEntrada(form);
  const totais = totaisEntrada(form);

  const salvar = (permitirExcedente = false) => {
    setTentouSalvar(true);
    if (erros.length) return;
    registrar.mutate(paraPayload(form, permitirExcedente), {
      onSuccess: (r) => {
        setExcedente(null);
        setResultado(r);
      },
      onError: (e) => {
        if (ehErroExcedente(e)) setExcedente(mensagemErro(e));
      },
    });
  };

  const itemSeries = form.itens.find((i) => i.uid === seriesUid) ?? null;
  const numeroPedido = form.pedido ? formatarNumeroPedido(form.pedido.numero_pedido) : null;
  const rotulo = "text-[11px] font-bold uppercase text-slate-500";

  return (
    <div className="space-y-4">
      <input
        ref={arquivoRef}
        type="file"
        accept=".xml,.pdf,image/*"
        className="hidden"
        onChange={(e) => e.target.files?.[0] && void importarArquivo(e.target.files[0])}
      />

      <div className="flex flex-col md:flex-row md:items-center justify-between gap-3">
        <p className="text-sm text-slate-500">XML da NF-e é lido no navegador; PDF e imagem passam pela leitura por IA.</p>
        <div className="flex flex-wrap gap-2">
          <Button variant="outline" onClick={limpar} className="gap-2 bg-white text-slate-600">
            <Eraser className="w-4 h-4" /> Limpar
          </Button>
          <Button onClick={() => arquivoRef.current?.click()} disabled={lendo} className="gap-2 bg-indigo-600 hover:bg-indigo-700 text-white">
            {lendo ? <Loader2 className="w-4 h-4 animate-spin" /> : <Bot className="w-4 h-4" />} Importar XML / PDF / imagem
          </Button>
        </div>
      </div>

      {/* Ordem de compra */}
      <section className="bg-white border border-slate-200 rounded-xl p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
        <div className="flex items-center gap-2 min-w-0 text-sm">
          <ShoppingCart className="w-4 h-4 text-indigo-600 shrink-0" />
          {form.pedido ? (
            <span className="truncate">
              Recebendo <strong className="font-mono text-indigo-700">{numeroPedido}</strong>
              {form.pedido.fornecedor_nome && ` · ${form.pedido.fornecedor_nome}`} ·{" "}
              {form.itens.filter((i) => i.pedidoItem).length} de {form.pedido.itens.filter((i) => i.restante > 0).length} item(ns) pendente(s) na nota
            </span>
          ) : (
            <span className="text-slate-500">Entrada avulsa (sem ordem de compra).</span>
          )}
        </div>
        <div className="flex gap-2 shrink-0">
          {form.pedido && (
            <Button variant="ghost" size="sm" onClick={desvincularPedido} className="gap-1 text-slate-500">
              <X className="w-4 h-4" /> Desvincular
            </Button>
          )}
          <Button variant="outline" size="sm" onClick={() => setModalPedido(true)} disabled={vinculandoPedido} className="gap-2 bg-white">
            {vinculandoPedido ? <Loader2 className="w-4 h-4 animate-spin" /> : <ShoppingCart className="w-4 h-4" />}
            {form.pedido ? "Trocar ordem" : "Receber ordem de compra"}
          </Button>
        </div>
      </section>

      {/* Dados da nota */}
      <section className="bg-white border border-slate-200 rounded-xl p-4 space-y-3">
        <h3 className="text-sm font-bold text-slate-700 flex items-center gap-2">
          <FileText className="w-4 h-4 text-indigo-600" /> Dados da nota
        </h3>
        <div className="grid grid-cols-1 md:grid-cols-[minmax(0,2fr)_minmax(0,1fr)_minmax(0,1fr)_minmax(0,1fr)] gap-3">
          <div className="space-y-1 min-w-0">
            <span className={rotulo}>Fornecedor / emitente *</span>
            <div className="flex gap-1 min-w-0">
              <Button
                variant="outline"
                onClick={() => setModalFornecedor("fornecedor")}
                className={`flex-1 min-w-0 justify-start gap-2 font-normal ${form.fornecedor.id ? "bg-emerald-50 border-emerald-200" : "bg-white"}`}
              >
                <Truck className="w-4 h-4 shrink-0 text-indigo-500" />
                <span className={`truncate ${form.fornecedor.nome ? "text-slate-800" : "text-slate-400"}`}>
                  {form.fornecedor.nome || "Selecionar fornecedor..."}
                </span>
              </Button>
              {!form.fornecedor.id && form.fornecedor.nome && (
                <Button variant="outline" size="icon" onClick={cadastrarFornecedorDaNota} title="Cadastrar com os dados da nota" aria-label="Cadastrar fornecedor da nota">
                  <UserPlus className="w-4 h-4" />
                </Button>
              )}
            </div>
            {!form.fornecedor.id && form.fornecedor.nome && (
              <p className="text-[11px] text-amber-700">
                Não cadastrado{form.fornecedor.documento ? ` (${form.fornecedor.documento})` : ""}: cadastre para gerar o financeiro e vincular a OC.
              </p>
            )}
          </div>
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Nº do documento *</span>
            <Input value={form.documento} onChange={(e) => atualizar({ documento: e.target.value })} className="bg-white" />
          </label>
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Emissão</span>
            <Input type="date" value={form.data_emissao} onChange={(e) => atualizar({ data_emissao: e.target.value })} className="bg-white" />
          </label>
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>CFOP / natureza</span>
            <Input value={form.cfop} onChange={(e) => atualizar({ cfop: e.target.value })} className="bg-white" />
          </label>
        </div>
        <div className="grid grid-cols-1 md:grid-cols-[minmax(0,2fr)_minmax(0,1fr)] gap-3">
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Chave de acesso (44 dígitos)</span>
            <Input value={form.chave_acesso} onChange={(e) => atualizar({ chave_acesso: e.target.value })} className="bg-white font-mono text-xs" />
          </label>
          <label className="space-y-1 min-w-0">
            <span className={`${rotulo} flex items-center gap-1`}>
              <MapPin className="w-3 h-3" /> Local de entrada *
            </span>
            <Select value={form.local_id || undefined} onValueChange={(v) => atualizar({ local_id: v })}>
              <SelectTrigger className="bg-white min-w-0 [&>span]:truncate">
                <SelectValue placeholder={locais.isLoading ? "Carregando..." : "Selecione..."} />
              </SelectTrigger>
              <SelectContent>
                {(locais.data ?? []).map((l) => (
                  <SelectItem key={l.id} value={l.id}>
                    {l.nome}
                    {l.padrao_entrada ? " (padrão de entrada)" : ""}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </label>
        </div>
        <label className="space-y-1 block">
          <span className={rotulo}>Observações</span>
          <Textarea value={form.observacoes} onChange={(e) => atualizar({ observacoes: e.target.value })} className="bg-white min-h-[40px] h-10 text-sm" />
        </label>
      </section>

      {/* Frete e impostos */}
      <section className="bg-white border border-slate-200 rounded-xl p-4 space-y-3">
        <h3 className="text-sm font-bold text-slate-700 flex items-center gap-2">
          <Calculator className="w-4 h-4 text-indigo-600" /> Frete e impostos
        </h3>
        <div className="grid grid-cols-1 md:grid-cols-[minmax(0,1.3fr)_minmax(0,1.5fr)_minmax(0,1fr)] gap-3">
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Modalidade do frete</span>
            <Select value={form.modalidade_frete} onValueChange={(v) => atualizar({ modalidade_frete: v })}>
              <SelectTrigger className="bg-white min-w-0 [&>span]:truncate">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {MODALIDADES_FRETE.map((m) => (
                  <SelectItem key={m.valor} value={m.valor}>
                    {m.rotulo}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </label>
          <div className="space-y-1 min-w-0">
            <span className={rotulo}>Transportadora</span>
            <div className="flex gap-1 min-w-0">
              <Button variant="outline" onClick={() => setModalFornecedor("transportadora")} className="flex-1 min-w-0 justify-start gap-2 bg-white font-normal">
                <Truck className="w-4 h-4 shrink-0 text-slate-400" />
                <span className={`truncate ${form.transportadora ? "text-slate-800" : "text-slate-400"}`}>{form.transportadora?.nome ?? "Nenhuma"}</span>
              </Button>
              {form.transportadora && (
                <Button variant="ghost" size="icon" onClick={() => atualizar({ transportadora: null })} aria-label="Remover transportadora">
                  <X className="w-4 h-4" />
                </Button>
              )}
            </div>
          </div>
          <label className="space-y-1 min-w-0">
            <span className={rotulo}>Frete (R$)</span>
            <Input inputMode="decimal" value={form.valores.frete} onChange={(e) => atualizar({ valores: { ...form.valores, frete: e.target.value } })} className="bg-white" />
          </label>
        </div>
        {freteComCte(form.modalidade_frete) && (
          <div className="grid grid-cols-1 md:grid-cols-[minmax(0,1fr)_minmax(0,2fr)] gap-3 p-3 rounded-lg bg-slate-50 border border-slate-100">
            <label className="space-y-1 min-w-0">
              <span className={rotulo}>Nº do CT-e</span>
              <Input value={form.cte_numero} onChange={(e) => atualizar({ cte_numero: e.target.value })} className="bg-white" />
            </label>
            <label className="space-y-1 min-w-0">
              <span className={rotulo}>Chave do CT-e</span>
              <Input value={form.cte_chave} onChange={(e) => atualizar({ cte_chave: e.target.value })} className="bg-white font-mono text-xs" />
            </label>
          </div>
        )}
        <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-2">
          {(
            [
              ["icms", "ICMS"],
              ["icms_st", "ICMS ST"],
              ["ipi", "IPI"],
              ["pis", "PIS"],
              ["cofins", "COFINS"],
              ["outros", "Outros"],
            ] as const
          ).map(([chave, nome]) => (
            <label key={chave} className="space-y-1 min-w-0">
              <span className="text-[10px] font-bold uppercase text-slate-500">{nome} (R$)</span>
              <Input
                inputMode="decimal"
                value={form.valores[chave]}
                onChange={(e) => atualizar({ valores: { ...form.valores, [chave]: e.target.value } })}
                className="h-8 bg-white text-sm"
              />
            </label>
          ))}
        </div>
      </section>

      {/* Itens */}
      <section className="bg-white border border-slate-200 rounded-xl p-4 space-y-3">
        <div className="flex items-center justify-between gap-2">
          <h3 className="text-sm font-bold text-slate-700">Itens da nota ({form.itens.length})</h3>
          <Button variant="outline" size="sm" onClick={() => setModalProduto({ modo: "adicionar" })} className="gap-2 bg-white">
            <Plus className="w-4 h-4" /> Adicionar do catálogo
          </Button>
        </div>
        <ItensEntrada
          itens={form.itens}
          numeroPedido={numeroPedido}
          onAlterar={alterarItem}
          onRemover={(uid) => setForm((f) => ({ ...f, itens: f.itens.filter((i) => i.uid !== uid) }))}
          onVincular={(uid) => setModalProduto({ modo: "vincular", uid })}
          onSeries={setSeriesUid}
        />
      </section>

      <FinanceiroEntrada
        form={form}
        categorias={categorias.data ?? []}
        totalNota={totais.nota}
        totalParcelas={totais.parcelas}
        onChange={atualizar}
      />

      {tentouSalvar && erros.length > 0 && (
        <div className="p-3 rounded-lg border border-red-200 bg-red-50 text-sm text-red-700 space-y-1">
          {erros.map((e) => (
            <p key={e} className="flex items-start gap-2">
              <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" /> {e}
            </p>
          ))}
        </div>
      )}

      <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-4 bg-slate-800 text-white rounded-xl p-4">
        <div className="flex flex-wrap gap-6">
          <div>
            <p className="text-slate-400 text-[11px] uppercase">Produtos</p>
            <p className="font-semibold">{formatarMoeda(totais.produtos)}</p>
          </div>
          <div>
            <p className="text-slate-400 text-[11px] uppercase">Frete</p>
            <p className="font-semibold text-amber-300">{formatarMoeda(totais.frete)}</p>
          </div>
          <div>
            <p className="text-slate-400 text-[11px] uppercase">ST + IPI</p>
            <p className="font-semibold text-amber-300">{formatarMoeda(totais.ipiSt)}</p>
          </div>
          <div className="pl-6 border-l border-slate-600">
            <p className="text-slate-300 text-[11px] uppercase font-bold">Total da nota</p>
            <p className="text-2xl font-bold text-emerald-400">{formatarMoeda(totais.nota)}</p>
          </div>
        </div>
        <Button
          onClick={() => salvar(false)}
          disabled={registrar.isPending || form.itens.length === 0}
          className="h-12 px-6 gap-2 bg-emerald-500 hover:bg-emerald-600 text-white"
        >
          {registrar.isPending ? <Loader2 className="w-5 h-5 animate-spin" /> : <Save className="w-5 h-5" />} Lançar entrada
        </Button>
      </div>

      {lendo && (
        <div className="fixed inset-0 z-[10000] flex flex-col items-center justify-center bg-slate-900/60 backdrop-blur-sm text-white">
          <Bot className="w-14 h-14 animate-bounce text-indigo-300 mb-3" />
          <p className="text-lg font-bold">Lendo o documento...</p>
          <p className="text-sm text-slate-300">Extraindo emitente, itens, impostos e duplicatas.</p>
        </div>
      )}

      <AlertDialog open={!!excedente} onOpenChange={(v) => !v && !registrar.isPending && setExcedente(null)}>
        <AlertDialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-lg">
          <AlertDialogHeader>
            <AlertDialogTitle>Recebimento acima da ordem de compra</AlertDialogTitle>
            <AlertDialogDescription>
              {excedente} Se o fornecedor realmente entregou a mais, confirme: a quantidade recebida do item passará da pedida e a
              ordem será concluída. Caso contrário, volte e ajuste a quantidade.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={registrar.isPending}>Voltar e ajustar</AlertDialogCancel>
            <Button onClick={() => salvar(true)} disabled={registrar.isPending} className="gap-2 bg-amber-600 hover:bg-amber-700 text-white">
              {registrar.isPending && <Loader2 className="w-4 h-4 animate-spin" />} Lançar com excedente
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>

      <ResultadoEntradaDialog
        resultado={resultado}
        onFechar={() => {
          setResultado(null);
          limpar();
        }}
        onVerHistorico={
          onVerHistorico
            ? () => {
                setResultado(null);
                limpar();
                onVerHistorico();
              }
            : undefined
        }
      />

      <SeriesDialog
        aberto={!!itemSeries?.produto}
        produto={itemSeries?.produto?.nome ?? ""}
        quantidade={itemSeries ? quantidadeItem(itemSeries) : 0}
        series={itemSeries?.series ?? []}
        onFechar={() => setSeriesUid(null)}
        onSalvar={(series) => seriesUid && alterarItem(seriesUid, { series })}
      />

      <ProdutoSearchModal
        isOpen={modalProduto !== null}
        onClose={() => setModalProduto(null)}
        onSelect={(p) => void escolherProduto(p)}
        titulo={modalProduto?.modo === "vincular" ? "Vincular item da nota ao catálogo" : "Adicionar produto à entrada"}
      />
      <FornecedorSearchModal
        isOpen={modalFornecedor !== null}
        onClose={() => setModalFornecedor(null)}
        titulo={modalFornecedor === "transportadora" ? "Selecionar transportadora" : "Selecionar fornecedor"}
        onSelect={(f) =>
          modalFornecedor === "transportadora"
            ? atualizar({ transportadora: { id: f.id, nome: nomeFornecedor(f) } })
            : atualizar({ fornecedor: { id: f.id, nome: nomeFornecedor(f), documento: f.cnpj_cpf } })
        }
      />
      <PedidoCompraSearchModal
        isOpen={modalPedido}
        onClose={() => setModalPedido(false)}
        fornecedorId={form.fornecedor.id}
        onSelect={(p) => void vincularPedido(p.id)}
      />
    </div>
  );
}
