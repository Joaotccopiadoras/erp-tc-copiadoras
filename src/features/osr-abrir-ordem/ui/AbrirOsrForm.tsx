import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Building2, ClipboardList, HardHat, Loader2, Recycle, Save, Wrench, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Textarea } from "@/shared/components/ui/textarea";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { formatarData } from "@/shared/lib/format";
import { ClienteSearchModal, formatarCodigoCliente, nomeCliente, type ClienteResumo } from "@/entities/cliente";
import { TecnicoSearchModal, type Tecnico } from "@/entities/tecnico";
import type { ProdutoResumo } from "@/entities/produto";
import { dataRequisicao, type RequisicaoDemanda } from "@/entities/requisicao";
import { OstSearchModal, buscarOst, formatarNumeroOst, type OstResumo } from "@/entities/ost";
import { formatarNumeroOsr } from "@/entities/osr";
import { MAX_ITENS_REQUISICAO, novoItemRascunho, type ItemRascunho } from "../model/types";
import { useAbrirOsr, validarAbertura } from "../model/useAbrirOsr";
import { ItensRascunhoEditor } from "./ItensRascunhoEditor";

type ModalCabecalho = "cliente" | "tecnico" | "ost" | null;

interface Props {
  /** Demanda de origem (Logística > Requisições). */
  requisicao?: RequisicaoDemanda | null;
  /** OST de origem (Ordens de Serviço > "Abrir OSR", via /recondicionamento?ost=<id>). */
  ostId?: string | null;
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

export function AbrirOsrForm({ requisicao, ostId, onCancelar, onCriada }: Props) {
  // OST de origem: a vinda pela URL até o usuário escolher outra (undefined = não mexeu)
  const { data: ostInicial, isLoading: carregandoOst } = useQuery({
    queryKey: ["ost", "detalhe", ostId],
    queryFn: () => buscarOst(ostId!),
    enabled: !!ostId && !requisicao,
  });
  const [ostEscolhida, setOstEscolhida] = useState<OstResumo | null | undefined>(undefined);
  const ost = requisicao ? null : ostEscolhida !== undefined ? ostEscolhida : (ostInicial ?? null);
  // Cliente: o da OST até o usuário escolher outro
  const [clienteEscolhido, setCliente] = useState<ClienteResumo | null | undefined>(undefined);
  const cliente = clienteEscolhido !== undefined ? clienteEscolhido : (ost?.cliente ?? null);
  const [tecnico, setTecnico] = useState<Tecnico | null>(null);
  const [observacoes, setObservacoes] = useState("");
  const [itens, setItens] = useState<ItemRascunho[]>(() =>
    requisicao ? itensDaRequisicao(requisicao) : [novoItemRascunho()],
  );
  const [modal, setModal] = useState<ModalCabecalho>(null);
  const abrir = useAbrirOsr();

  const salvar = () => {
    const input = {
      clienteId: cliente?.id ?? null,
      tecnicoId: tecnico?.id ?? null,
      observacoes,
      requisicaoId: requisicao?.id ?? null,
      ostId: ost?.id ?? null,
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
          description: requisicao
            ? "Requisição encaminhada ao recondicionamento."
            : ost
              ? `Itens registrados como recolhidos na ${formatarNumeroOst(ost.numero_os)}.`
              : undefined,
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

      <div className="p-4 sm:p-6 space-y-6">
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

        {!requisicao && (
          <div className="space-y-2">
            <label className="text-xs font-bold text-slate-500 uppercase">OST de origem (opcional)</label>
            <div className="flex gap-2">
              <Button
                variant="outline"
                onClick={() => setModal("ost")}
                className="flex-1 justify-start gap-2 font-normal bg-white overflow-hidden"
              >
                {carregandoOst ? (
                  <Loader2 className="w-4 h-4 animate-spin text-slate-400 shrink-0" />
                ) : (
                  <Wrench className="w-4 h-4 text-slate-400 shrink-0" />
                )}
                {ost ? (
                  <span className="truncate">
                    <span className="font-mono font-bold mr-2">{formatarNumeroOst(ost.numero_os)}</span>
                    {ost.equipamento}
                    {ost.numero_serie && <span className="font-mono text-slate-500"> · S/N {ost.numero_serie}</span>}
                  </span>
                ) : (
                  <span className="text-slate-400 truncate">Sem OST — clique para escolher a OST do recolhimento</span>
                )}
              </Button>
              {ost && (
                <Button variant="ghost" size="icon" onClick={() => setOstEscolhida(null)} title="Remover OST">
                  <X className="w-4 h-4" />
                </Button>
              )}
            </div>
            {ost && (
              <p className="text-[11px] text-sky-800 bg-sky-50 border border-sky-200 rounded-md px-2 py-1">
                Os itens ficam registrados como recolhidos nesta OST (e no equipamento dela). Contadores e reinstalação
                são informados depois, no item da OSR.
              </p>
            )}
          </div>
        )}

        {/* Cabeçalho da OSR */}
        <div className="grid grid-cols-1 md:grid-cols-4 gap-4">
          <div className="space-y-2 md:col-span-2">
            <label className="text-xs font-bold text-slate-500 uppercase">Cliente de origem</label>
            <div className="flex gap-2">
              <Button
                variant="outline"
                onClick={() => setModal("cliente")}
                className="flex-1 justify-start gap-2 font-normal bg-white overflow-hidden"
              >
                <Building2 className="w-4 h-4 text-slate-400 shrink-0" />
                {cliente ? (
                  <span className="truncate">
                    <span className="font-mono font-bold mr-2">{formatarCodigoCliente(cliente.codigo_sequencial)}</span>
                    {nomeCliente(cliente)}
                  </span>
                ) : (
                  <span className="text-slate-400 truncate">Estoque próprio (código 0000) — clique para escolher</span>
                )}
              </Button>
              {cliente && (
                <Button variant="ghost" size="icon" onClick={() => setCliente(null)} title="Limpar cliente">
                  <X className="w-4 h-4" />
                </Button>
              )}
            </div>
          </div>

          <div className="space-y-2 md:col-span-2">
            <label className="text-xs font-bold text-slate-500 uppercase">Técnico responsável *</label>
            <Button
              variant="outline"
              onClick={() => setModal("tecnico")}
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

        <ItensRascunhoEditor itens={itens} setItens={setItens} clienteCabecalho={cliente} />

        <div className="flex flex-col-reverse sm:flex-row justify-end gap-2 pt-4 border-t">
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
      <ClienteSearchModal isOpen={modal === "cliente"} onClose={() => setModal(null)} onSelect={setCliente} />
      <OstSearchModal
        isOpen={modal === "ost"}
        onClose={() => setModal(null)}
        titulo="OST de origem"
        onSelect={(o) => {
          setOstEscolhida(o);
          // passa a seguir o cliente da OST escolhida
          setCliente(undefined);
        }}
      />
      <TecnicoSearchModal
        isOpen={modal === "tecnico"}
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
    </div>
  );
}
