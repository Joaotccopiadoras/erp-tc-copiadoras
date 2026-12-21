import { useState } from "react";
import { ArrowRight, ClipboardList, PackageSearch, PencilLine, User, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { ProdutoSearchModal } from "@/entities/produto";
import { MOTIVO_OUTROS, MOTIVOS_POR_SETOR, PRIORIDADES_REQ_INTERNA } from "@/entities/requisicao";
import { FORM_INICIAL, quantidadeNumerica, validarNovaRequisicao, type FormNovaRequisicao } from "../model/formulario";
import { useNovaRequisicao } from "../model/useNovaRequisicao";

interface Props {
  /** Chamado depois de enviar (ex.: voltar ao painel). */
  onEnviada?: () => void;
}

const LABEL = "text-sm font-bold text-slate-700";
const LABEL_ITEM = "text-sm font-bold text-indigo-900";

/** Formulário do colaborador: pede material do catálogo (modal pesquisável) ou item não cadastrado. */
export function NovaRequisicaoForm({ onEnviada }: Props) {
  const [form, setForm] = useState<FormNovaRequisicao>(FORM_INICIAL);
  const [buscandoProduto, setBuscandoProduto] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const nova = useNovaRequisicao();

  const alterar = (patch: Partial<FormNovaRequisicao>) => {
    setForm((f) => ({ ...f, ...patch }));
    setErro(null);
  };

  const enviar = () => {
    const motivo = validarNovaRequisicao(form);
    if (motivo) {
      setErro(motivo);
      return;
    }
    nova.mutate(
      {
        setor: form.setor,
        colaborador: form.colaborador,
        produtoId: form.avulso ? null : (form.produto?.id ?? null),
        produtoTexto: form.avulso ? form.itemAvulso : (form.produto?.nome ?? ""),
        quantidade: quantidadeNumerica(form.quantidade),
        motivo: form.motivo,
        prioridade: form.prioridade,
      },
      {
        onSuccess: () => {
          toast({ title: "Requisição enviada", description: "O estoquista verá o pedido no painel." });
          // Mantém setor e colaborador para pedidos em sequência
          setForm((f) => ({ ...FORM_INICIAL, setor: f.setor, colaborador: f.colaborador }));
          onEnviada?.();
        },
        onError: (e) => setErro(`Erro ao enviar: ${mensagemErro(e)}`),
      },
    );
  };

  return (
    <div className="bg-white p-4 sm:p-8 rounded-xl border shadow-sm max-w-3xl mx-auto space-y-6">
      <div className="text-center border-b pb-6">
        <div className="inline-flex items-center justify-center w-12 h-12 rounded-full bg-emerald-100 text-emerald-600 mb-3">
          <ClipboardList className="w-6 h-6" />
        </div>
        <h2 className="text-xl font-bold text-slate-800">Formulário de Requisição de Material</h2>
        <p className="text-slate-500 text-sm mt-1">Preencha os dados abaixo para solicitar itens ao estoquista ou comprador.</p>
      </div>

      <div className="space-y-5">
        <div className="grid grid-cols-1 md:grid-cols-2 gap-5">
          <div className="space-y-2">
            <label className={LABEL}>
              Setor solicitante <span className="text-red-500">*</span>
            </label>
            <Select value={form.setor} onValueChange={(v) => alterar({ setor: v, motivo: "" })}>
              <SelectTrigger className="bg-slate-50">
                <SelectValue placeholder="Selecione seu setor..." />
              </SelectTrigger>
              <SelectContent>
                {Object.keys(MOTIVOS_POR_SETOR).map((s) => (
                  <SelectItem key={s} value={s}>
                    {s}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="space-y-2">
            <label className={`${LABEL} flex items-center gap-2`}>
              <User className="w-4 h-4 text-slate-400" /> Nome do colaborador <span className="text-red-500">*</span>
            </label>
            <Input
              value={form.colaborador}
              onChange={(e) => alterar({ colaborador: e.target.value })}
              placeholder="Quem está pedindo?"
              maxLength={120}
              className="bg-slate-50"
            />
          </div>
        </div>

        <div className="p-4 sm:p-5 bg-indigo-50/50 border border-indigo-100 rounded-xl space-y-5">
          <div className="grid grid-cols-1 md:grid-cols-4 gap-4">
            <div className="space-y-2 md:col-span-3 min-w-0">
              <div className="flex items-center justify-between gap-2">
                <label className={LABEL_ITEM}>
                  Produto / material necessário <span className="text-red-500">*</span>
                </label>
                <button
                  type="button"
                  className="text-xs font-semibold text-indigo-700 hover:underline"
                  onClick={() => alterar({ avulso: !form.avulso })}
                >
                  {form.avulso ? "Escolher do catálogo" : "Item não cadastrado?"}
                </button>
              </div>
              {form.avulso ? (
                <div className="relative">
                  <PencilLine className="w-4 h-4 absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400" />
                  <Input
                    value={form.itemAvulso}
                    onChange={(e) => alterar({ itemAvulso: e.target.value })}
                    placeholder="Descreva o item que não está no catálogo..."
                    maxLength={200}
                    className="bg-white border-indigo-200 pl-8"
                  />
                </div>
              ) : (
                <div className="flex gap-2 min-w-0">
                  <button
                    type="button"
                    onClick={() => setBuscandoProduto(true)}
                    className="flex-1 min-w-0 h-10 px-3 rounded-md border border-indigo-200 bg-white text-left text-sm flex items-center gap-2 hover:border-indigo-400"
                  >
                    <PackageSearch className="w-4 h-4 text-slate-400 shrink-0" />
                    {form.produto ? (
                      <span className="truncate" title={form.produto.nome}>
                        {form.produto.sku && <span className="font-mono font-semibold text-slate-600 mr-1">{form.produto.sku}</span>}
                        {form.produto.nome}
                      </span>
                    ) : (
                      <span className="text-slate-400">Buscar no catálogo...</span>
                    )}
                  </button>
                  {form.produto && (
                    <Button variant="ghost" size="icon" onClick={() => alterar({ produto: null })} title="Limpar produto">
                      <X className="w-4 h-4" />
                    </Button>
                  )}
                </div>
              )}
              {form.avulso && (
                <p className="text-[11px] text-amber-700">
                  Item fora do catálogo não tem baixa automática: o estoquista poderá enviar para compras.
                </p>
              )}
            </div>
            <div className="space-y-2">
              <label className={LABEL_ITEM}>
                Quantidade <span className="text-red-500">*</span>
              </label>
              <Input
                inputMode="decimal"
                value={form.quantidade}
                onChange={(e) => alterar({ quantidade: e.target.value })}
                className="bg-white border-indigo-200 text-center font-bold"
              />
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div className="space-y-2">
              <label className={LABEL_ITEM}>
                Aplicação / destinação (centro de custo) <span className="text-red-500">*</span>
              </label>
              <Select value={form.motivo} onValueChange={(v) => alterar({ motivo: v })} disabled={!form.setor}>
                <SelectTrigger className="bg-white border-indigo-200">
                  <SelectValue placeholder={form.setor ? "Para onde vai este material?" : "Selecione o setor primeiro"} />
                </SelectTrigger>
                <SelectContent>
                  {(MOTIVOS_POR_SETOR[form.setor] ?? []).map((m) => (
                    <SelectItem key={m} value={m}>
                      {m}
                    </SelectItem>
                  ))}
                  <SelectItem value={MOTIVO_OUTROS}>Outros</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="space-y-2">
              <label className={LABEL_ITEM}>
                Prioridade <span className="text-red-500">*</span>
              </label>
              <Select value={form.prioridade} onValueChange={(v) => alterar({ prioridade: v })}>
                <SelectTrigger className="bg-white border-indigo-200">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {PRIORIDADES_REQ_INTERNA.map((p) => (
                    <SelectItem key={p.valor} value={p.valor}>
                      {p.descricao}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
          </div>
        </div>
      </div>

      {erro && (
        <p role="alert" className="text-sm text-red-700 bg-red-50 border border-red-200 rounded-lg p-3">
          {erro}
        </p>
      )}

      <div className="pt-4 border-t">
        <Button
          onClick={enviar}
          disabled={nova.isPending}
          className="w-full h-12 bg-emerald-600 hover:bg-emerald-700 text-white font-bold text-base shadow-md gap-2"
        >
          {nova.isPending ? (
            "Enviando..."
          ) : (
            <>
              <ArrowRight className="w-5 h-5" /> Enviar requisição ao estoque/compras
            </>
          )}
        </Button>
      </div>

      <ProdutoSearchModal
        isOpen={buscandoProduto}
        onClose={() => setBuscandoProduto(false)}
        onSelect={(p) => {
          alterar({ produto: p });
          setBuscandoProduto(false);
        }}
      />
    </div>
  );
}
