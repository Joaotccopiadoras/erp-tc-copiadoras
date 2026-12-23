import { useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { ArrowRight, ArrowRightLeft, Loader2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { Input } from "@/shared/components/ui/input";
import { Label } from "@/shared/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Textarea } from "@/shared/components/ui/textarea";
import { toast } from "@/shared/hooks/use-toast";
import { parseDecimalBR } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { listarSaldosProduto } from "@/entities/estoque";
import { listarLocaisAtivos } from "@/entities/local-estoque";
import { formatarQtd } from "@/entities/produto";
import type { ProdutoMovimentavel } from "../model/types";
import { useMovimentarEstoque } from "../model/useMovimentacaoEstoque";

interface Props {
  produto: ProdutoMovimentavel | null;
  onFechar: () => void;
}

/**
 * Transferência entre locais pelo motor (TRANSFERENCIA): sai da origem e entra
 * no destino na mesma transação. Nunca deixa a origem negativa.
 */
export function TransferirEstoqueDialog({ produto, onFechar }: Props) {
  const aberto = produto !== null;
  const [origem, setOrigem] = useState("");
  const [destino, setDestino] = useState("");
  const [quantidade, setQuantidade] = useState("");
  const [observacao, setObservacao] = useState("");
  const mov = useMovimentarEstoque();

  const saldos = useQuery({
    queryKey: ["estoque", "saldos", produto?.id],
    queryFn: () => listarSaldosProduto(produto!.id),
    enabled: aberto,
  });
  const locais = useQuery({ queryKey: ["estoque", "locais-ativos"], queryFn: listarLocaisAtivos, enabled: aberto });

  const origens = useMemo(() => (saldos.data ?? []).filter((s) => s.ativo && s.quantidade_disponivel > 0), [saldos.data]);
  const saldoOrigem = origens.find((s) => s.local_id === origem)?.quantidade_disponivel ?? 0;
  const saldoDestino = (saldos.data ?? []).find((s) => s.local_id === destino)?.quantidade_disponivel ?? 0;
  const qtd = parseDecimalBR(quantidade);
  const unidade = produto?.unidade_medida || "un";

  const erro =
    !origem || !destino
      ? null
      : origem === destino
        ? "Origem e destino precisam ser diferentes."
        : qtd <= 0
          ? null
          : unidade === "un" && !Number.isInteger(qtd)
            ? "Produto controlado em unidades inteiras."
            : qtd > saldoOrigem
              ? `Saldo insuficiente na origem (${formatarQtd(saldoOrigem)}).`
              : null;
  const podeSalvar = !!origem && !!destino && qtd > 0 && !erro && !mov.isPending;

  const fechar = () => {
    setOrigem("");
    setDestino("");
    setQuantidade("");
    setObservacao("");
    onFechar();
  };

  const salvar = () => {
    if (!produto || !podeSalvar) return;
    mov.mutate(
      {
        produto_id: produto.id,
        tipo: "TRANSFERENCIA",
        quantidade: qtd,
        local_origem_id: origem,
        local_destino_id: destino,
        origem_modulo: "MANUAL",
        observacao: observacao.trim() || null,
        centro_custo: "Transferência entre locais",
      },
      {
        onSuccess: (r) => {
          toast({
            title: "Transferência registrada",
            description: `${formatarQtd(qtd)} ${unidade} de "${r.local_origem?.nome}" para "${r.local_destino?.nome}".`,
          });
          fechar();
        },
        onError: (e) => toast({ title: "Não foi possível transferir", description: mensagemErro(e), variant: "destructive" }),
      },
    );
  };

  return (
    <Dialog open={aberto} onOpenChange={(o) => !o && fechar()}>
      <DialogContent className="max-w-lg grid-cols-[minmax(0,1fr)] w-[calc(100vw-2rem)] max-h-[90vh] overflow-y-auto overflow-x-hidden">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <ArrowRightLeft className="w-5 h-5 text-indigo-600" /> Transferir entre locais
          </DialogTitle>
          <DialogDescription className="truncate pr-6">
            {produto?.sku ? `${produto.sku} · ` : ""}
            {produto?.nome}
          </DialogDescription>
        </DialogHeader>

        {saldos.isLoading || locais.isLoading ? (
          <p className="flex items-center gap-2 text-sm text-slate-500">
            <Loader2 className="w-4 h-4 animate-spin" /> Carregando saldos...
          </p>
        ) : origens.length === 0 ? (
          <p className="text-sm text-amber-800 bg-amber-50 border border-amber-200 rounded-md p-3">
            Nenhum local ativo tem saldo positivo deste produto para transferir.
          </p>
        ) : (
          <div className="space-y-4 min-w-0">
            <div className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] gap-2 items-end">
              <div className="space-y-1.5 min-w-0">
                <Label>Origem</Label>
                <Select value={origem} onValueChange={setOrigem}>
                  <SelectTrigger className="min-w-0 [&>span]:truncate">
                    <SelectValue placeholder="De onde sai" />
                  </SelectTrigger>
                  <SelectContent>
                    {origens.map((s) => (
                      <SelectItem key={s.local_id} value={s.local_id}>
                        {s.local_nome} · {formatarQtd(s.quantidade_disponivel)}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </div>
              <ArrowRight className="hidden sm:block w-4 h-4 text-slate-400 mb-3" />
              <div className="space-y-1.5 min-w-0">
                <Label>Destino</Label>
                <Select value={destino} onValueChange={setDestino}>
                  <SelectTrigger className="min-w-0 [&>span]:truncate">
                    <SelectValue placeholder="Para onde vai" />
                  </SelectTrigger>
                  <SelectContent>
                    {(locais.data ?? [])
                      .filter((l) => l.id !== origem)
                      .map((l) => (
                        <SelectItem key={l.id} value={l.id}>
                          {l.nome}
                        </SelectItem>
                      ))}
                  </SelectContent>
                </Select>
              </div>
            </div>

            <div className="space-y-1.5">
              <Label htmlFor="transf-qtd">Quantidade ({unidade})</Label>
              <Input
                id="transf-qtd"
                inputMode="decimal"
                value={quantidade}
                onChange={(e) => setQuantidade(e.target.value)}
                placeholder="0"
              />
              {origem && destino && qtd > 0 && !erro && (
                <p className="text-xs text-slate-500">
                  Origem {formatarQtd(saldoOrigem)} → {formatarQtd(saldoOrigem - qtd)} · Destino {formatarQtd(saldoDestino)} →{" "}
                  {formatarQtd(saldoDestino + qtd)}
                </p>
              )}
              {erro && <p className="text-xs text-red-700">{erro}</p>}
            </div>

            <div className="space-y-1.5">
              <Label htmlFor="transf-obs">Observação (opcional)</Label>
              <Textarea id="transf-obs" rows={2} maxLength={500} value={observacao} onChange={(e) => setObservacao(e.target.value)} />
            </div>
          </div>
        )}

        <DialogFooter>
          <Button variant="outline" onClick={fechar} disabled={mov.isPending}>
            Cancelar
          </Button>
          <Button onClick={salvar} disabled={!podeSalvar}>
            {mov.isPending && <Loader2 className="w-4 h-4 mr-2 animate-spin" />} Transferir
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
