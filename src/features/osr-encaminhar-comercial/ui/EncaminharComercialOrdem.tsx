import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Briefcase, Loader2, Lock, Send } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Checkbox } from "@/shared/components/ui/checkbox";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/shared/components/ui/dialog";
import { formatarMoeda } from "@/shared/lib/format";
import {
  NumeroSerieTag,
  descricaoAtivo,
  formatarNumeroOsr,
  formatarNumeroPedido,
  listarCustosItens,
  type OsrOrdemDetalhe,
} from "@/entities/osr";
import {
  VALIDADE_MAXIMA_DIAS,
  VALIDADE_PADRAO_DIAS,
  descricaoPadrao,
  itensOrcaveis,
  montarItensOrcamento,
  podeEncaminhar,
  type LinhaOrcamento,
} from "../model/orcamento";
import { useEncaminharComercial } from "../model/useEncaminharComercial";

interface Props {
  ordem: OsrOrdemDetalhe;
  /** Administrador ou acesso financeiro: vê o custo real como referência (nunca vai ao orçamento). */
  podeVerCustos: boolean;
}

/** Linha "Comercial" do cabeçalho da OSR: orçamento ligado ou botão para encaminhar ao Comercial. */
export function EncaminharComercialOrdem({ ordem, podeVerCustos }: Props) {
  const [aberto, setAberto] = useState(false);
  const orcaveis = itensOrcaveis(ordem);

  if (!ordem.orcamento && orcaveis.length === 0) return null;

  return (
    <div className="flex flex-wrap items-center gap-2 min-w-0">
      <Briefcase className="w-4 h-4 text-slate-400 shrink-0" />
      {ordem.orcamento ? (
        <span className="min-w-0">
          <span className="font-mono font-bold mr-1">{formatarNumeroPedido(ordem.orcamento.numero_pedido)}</span>
          {ordem.orcamento.status ?? "Orçamento"} · {formatarMoeda(ordem.orcamento.valor_total ?? ordem.valor_orcado)}
          <span className="ml-2 text-[10px] font-bold uppercase px-1.5 py-0.5 rounded border bg-amber-50 text-amber-800 border-amber-200">
            {ordem.status_faturamento}
          </span>
        </span>
      ) : !ordem.cliente_id ? (
        <span className="text-slate-500">Defina o cliente da OSR para encaminhar o orçamento ao Comercial.</span>
      ) : ordem.status === "Cancelada" ? (
        <span className="text-slate-500">Sem orçamento</span>
      ) : (
        <>
          <span className="text-slate-500">Sem orçamento</span>
          <Button
            size="sm"
            variant="ghost"
            onClick={() => setAberto(true)}
            className="h-7 text-[11px] gap-1 text-indigo-700 hover:bg-indigo-50"
          >
            <Send className="w-3 h-3" /> Encaminhar ao Comercial
          </Button>
        </>
      )}
      {/* Montado só aberto: as linhas nascem dos itens atuais a cada abertura */}
      {aberto && podeEncaminhar(ordem) && (
        <EncaminharDialog ordem={ordem} podeVerCustos={podeVerCustos} aberto onFechar={() => setAberto(false)} />
      )}
    </div>
  );
}

function EncaminharDialog({
  ordem,
  podeVerCustos,
  aberto,
  onFechar,
}: Props & { aberto: boolean; onFechar: () => void }) {
  const encaminhar = useEncaminharComercial(ordem.id);
  const orcaveis = itensOrcaveis(ordem);
  const [linhas, setLinhas] = useState<Record<string, LinhaOrcamento>>(() =>
    Object.fromEntries(orcaveis.map((i) => [i.id, { incluir: true, descricao: descricaoPadrao(i), valor: "" }])),
  );
  const [validade, setValidade] = useState(String(VALIDADE_PADRAO_DIAS));
  const [condicao, setCondicao] = useState("");
  const [observacoes, setObservacoes] = useState("");
  const [tentou, setTentou] = useState(false);

  // Mesma chave do detalhe da OSR: reaproveita o cache
  const { data: custos } = useQuery({
    queryKey: ["osr", "custos", "itens", ordem.id],
    queryFn: () => listarCustosItens(ordem.id),
    enabled: aberto && podeVerCustos,
  });

  const { itens, total, erro: erroItens } = montarItensOrcamento(linhas);
  const validadeDias = parseInt(validade, 10);
  const erroValidade =
    !Number.isInteger(validadeDias) || validadeDias < 1 || validadeDias > VALIDADE_MAXIMA_DIAS
      ? `A validade deve ficar entre 1 e ${VALIDADE_MAXIMA_DIAS} dias.`
      : null;
  const erro = erroItens ?? erroValidade;

  const alterar = (itemId: string, patch: Partial<LinhaOrcamento>) =>
    setLinhas((atual) => ({ ...atual, [itemId]: { ...atual[itemId], ...patch } }));

  const confirmar = () => {
    setTentou(true);
    if (erro) return;
    encaminhar.mutate(
      { itens, opcoes: { validadeDias, condicaoPagamento: condicao, observacoes } },
      { onSuccess: onFechar },
    );
  };

  return (
    <Dialog open={aberto} onOpenChange={(v) => !v && !encaminhar.isPending && onFechar()}>
      <DialogContent className="max-w-[calc(100vw-1rem)] sm:max-w-2xl max-h-[90vh] overflow-y-auto p-4">
        <DialogHeader>
          <DialogTitle>Encaminhar ao Comercial</DialogTitle>
          <DialogDescription>
            Gera um orçamento no Comercial com origem {formatarNumeroOsr(ordem.numero_osr)} para{" "}
            {ordem.cliente?.nome_fantasia || ordem.cliente?.razao_social}. Só itens com carcaça do cliente. Os valores
            informados aqui são o preço ao cliente; o custo interno nunca vai para o orçamento.
          </DialogDescription>
        </DialogHeader>

        <div className="space-y-2">
          {orcaveis.map((item) => {
            const linha = linhas[item.id];
            const custo = custos?.[item.id];
            return (
              <div
                key={item.id}
                className={`rounded-lg border p-3 space-y-2 ${linha.incluir ? "bg-white" : "bg-slate-50 opacity-70"}`}
              >
                <label className="flex items-start gap-2 cursor-pointer">
                  <Checkbox
                    checked={linha.incluir}
                    onCheckedChange={(v) => alterar(item.id, { incluir: v === true })}
                    className="mt-0.5"
                  />
                  <span className="min-w-0 text-sm">
                    <span className="font-bold text-slate-800">{descricaoAtivo(item.ativo)}</span>
                    {item.ativo?.numero_serie?.trim() && (
                      <span className="ml-2 inline-block align-middle">
                        <NumeroSerieTag numero={item.ativo.numero_serie} />
                      </span>
                    )}
                    <span className="block text-[11px] text-slate-500">Status do item: {item.status}</span>
                  </span>
                </label>
                {linha.incluir && (
                  <div className="grid gap-2 sm:grid-cols-[minmax(0,1fr)_9rem]">
                    <div className="space-y-1 min-w-0">
                      <label className="text-[11px] font-bold text-slate-600">Descrição no orçamento</label>
                      <Input
                        value={linha.descricao}
                        onChange={(e) => alterar(item.id, { descricao: e.target.value })}
                        maxLength={300}
                        className="h-9 text-sm"
                      />
                    </div>
                    <div className="space-y-1">
                      <label className="text-[11px] font-bold text-slate-600">Valor (R$)</label>
                      <Input
                        value={linha.valor}
                        onChange={(e) => alterar(item.id, { valor: e.target.value })}
                        inputMode="decimal"
                        placeholder="0,00"
                        className="h-9 text-sm text-right font-mono"
                      />
                    </div>
                  </div>
                )}
                {linha.incluir && podeVerCustos && custo && (
                  <p className="text-[11px] text-slate-500 flex items-center gap-1">
                    <Lock className="w-3 h-3" /> Custo real (referência interna, não vai para o orçamento):{" "}
                    {formatarMoeda(custo.custo_real)}
                    {custo.custo_parcial && " (parcial)"}
                  </p>
                )}
              </div>
            );
          })}
        </div>

        <div className="grid gap-2 sm:grid-cols-[8rem_minmax(0,1fr)]">
          <div className="space-y-1">
            <label className="text-[11px] font-bold text-slate-600">Validade (dias)</label>
            <Input
              value={validade}
              onChange={(e) => setValidade(e.target.value.replace(/\D/g, ""))}
              inputMode="numeric"
              className="h-9 text-sm"
            />
          </div>
          <div className="space-y-1 min-w-0">
            <label className="text-[11px] font-bold text-slate-600">Condição de pagamento (opcional)</label>
            <Input
              value={condicao}
              onChange={(e) => setCondicao(e.target.value)}
              placeholder="Ex.: À vista, 30 dias"
              maxLength={120}
              className="h-9 text-sm"
            />
          </div>
          <div className="space-y-1 sm:col-span-2">
            <label className="text-[11px] font-bold text-slate-600">Observações (opcional)</label>
            <Textarea
              value={observacoes}
              onChange={(e) => setObservacoes(e.target.value)}
              rows={2}
              maxLength={1000}
              className="text-sm"
            />
          </div>
        </div>

        {tentou && erro && (
          <p role="alert" className="text-xs text-red-700 bg-red-50 border border-red-200 rounded p-2">
            {erro}
          </p>
        )}

        <DialogFooter className="flex-col-reverse sm:flex-row sm:items-center sm:justify-between gap-2">
          <p className="text-sm text-slate-600">
            Total do orçamento: <strong className="text-slate-900">{formatarMoeda(total)}</strong>
          </p>
          <div className="flex gap-2 justify-end">
            <Button variant="outline" onClick={onFechar} disabled={encaminhar.isPending}>
              Cancelar
            </Button>
            <Button onClick={confirmar} disabled={encaminhar.isPending} className="gap-2">
              {encaminhar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
              Gerar orçamento
            </Button>
          </div>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
