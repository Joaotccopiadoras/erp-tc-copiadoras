import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Loader2, PackagePlus } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { Input } from "@/shared/components/ui/input";
import { Label } from "@/shared/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Textarea } from "@/shared/components/ui/textarea";
import { toast } from "@/shared/hooks/use-toast";
import { formatarMoeda, parseDecimalBR } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { listarSaldosProduto, rotuloTipoMovimentacao, type TipoMovimentacao } from "@/entities/estoque";
import { listarLocaisAtivos } from "@/entities/local-estoque";
import { formatarQtd } from "@/entities/produto";
import { useMovimentarEstoque } from "../model/useMovimentacaoEstoque";
import type { ProdutoMovimentavel } from "../model/types";

type TipoManual = Exclude<TipoMovimentacao, "TRANSFERENCIA">;

const TIPOS: { valor: TipoManual; ajuda: string }[] = [
  { valor: "ENTRADA", ajuda: "Recebimento sem NF no sistema (ex.: doação, devolução). Com custo, recalcula o custo médio." },
  { valor: "SAIDA", ajuda: "Baixa avulsa (ex.: uso interno, amostra). Não deixa o saldo negativo." },
  { valor: "AJUSTE_POSITIVO", ajuda: "Correção para mais, com motivo." },
  { valor: "AJUSTE_NEGATIVO", ajuda: "Correção para menos (perda, avaria), com motivo. Não deixa o saldo negativo." },
];

interface Props {
  produto: ProdutoMovimentavel | null;
  onFechar: () => void;
}

/**
 * Movimentação manual pelo motor (origem MANUAL): entrada, saída ou ajuste
 * num local. Saída e ajuste negativo nunca deixam saldo negativo aqui.
 */
export function MovimentacaoManualDialog({ produto, onFechar }: Props) {
  const aberto = produto !== null;
  const [tipo, setTipo] = useState<TipoManual>("ENTRADA");
  const [local, setLocal] = useState("");
  const [quantidade, setQuantidade] = useState("");
  const [custo, setCusto] = useState("");
  const [documento, setDocumento] = useState("");
  const [motivo, setMotivo] = useState("");
  const mov = useMovimentarEstoque();

  const saldos = useQuery({
    queryKey: ["estoque", "saldos", produto?.id],
    queryFn: () => listarSaldosProduto(produto!.id),
    enabled: aberto,
  });
  const locais = useQuery({ queryKey: ["estoque", "locais-ativos"], queryFn: listarLocaisAtivos, enabled: aberto });

  const saida = tipo === "SAIDA" || tipo === "AJUSTE_NEGATIVO";
  const ajuste = tipo === "AJUSTE_POSITIVO" || tipo === "AJUSTE_NEGATIVO";
  const saldoLocal = (saldos.data ?? []).find((s) => s.local_id === local)?.quantidade_disponivel ?? 0;
  const qtd = parseDecimalBR(quantidade);
  const custoUnit = custo.trim() ? parseDecimalBR(custo) : null;
  const unidade = produto?.unidade_medida || "un";

  const erro =
    qtd <= 0 || !local
      ? null
      : unidade === "un" && !Number.isInteger(qtd)
        ? "Produto controlado em unidades inteiras."
        : saida && qtd > saldoLocal
          ? `Saldo insuficiente no local (${formatarQtd(saldoLocal)}).`
          : custoUnit !== null && custoUnit < 0
            ? "O custo não pode ser negativo."
            : null;
  const faltaMotivo = ajuste && motivo.trim().length < 5;
  const podeSalvar = !!local && qtd > 0 && !erro && !faltaMotivo && !mov.isPending;

  const fechar = () => {
    setTipo("ENTRADA");
    setLocal("");
    setQuantidade("");
    setCusto("");
    setDocumento("");
    setMotivo("");
    onFechar();
  };

  const salvar = () => {
    if (!produto || !podeSalvar) return;
    mov.mutate(
      {
        produto_id: produto.id,
        tipo,
        quantidade: qtd,
        local_origem_id: saida ? local : null,
        local_destino_id: saida ? null : local,
        custo_unitario: tipo === "ENTRADA" ? custoUnit : null,
        origem_modulo: "MANUAL",
        documento_ref: documento.trim() || null,
        observacao: motivo.trim() || null,
        centro_custo: ajuste ? "Ajuste manual" : "Movimentação manual",
      },
      {
        onSuccess: (r) => {
          const lado = saida ? r.local_origem : r.local_destino;
          toast({
            title: `${rotuloTipoMovimentacao(tipo)} registrada`,
            description: `${formatarQtd(qtd)} ${unidade} em "${lado?.nome}": ${formatarQtd(Number(lado?.saldo_anterior ?? 0))} → ${formatarQtd(Number(lado?.saldo_atual ?? 0))}.`,
          });
          fechar();
        },
        onError: (e) => toast({ title: "Não foi possível movimentar", description: mensagemErro(e), variant: "destructive" }),
      },
    );
  };

  return (
    <Dialog open={aberto} onOpenChange={(o) => !o && fechar()}>
      <DialogContent className="max-w-lg grid-cols-[minmax(0,1fr)] w-[calc(100vw-2rem)] max-h-[90vh] overflow-y-auto overflow-x-hidden">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <PackagePlus className="w-5 h-5 text-emerald-600" /> Movimentação manual
          </DialogTitle>
          <DialogDescription className="truncate pr-6">
            {produto?.sku ? `${produto.sku} · ` : ""}
            {produto?.nome}
          </DialogDescription>
        </DialogHeader>

        {saldos.isLoading || locais.isLoading ? (
          <p className="flex items-center gap-2 text-sm text-slate-500">
            <Loader2 className="w-4 h-4 animate-spin" /> Carregando locais...
          </p>
        ) : (
          <div className="space-y-4 min-w-0">
            <div className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] gap-3">
              <div className="space-y-1.5 min-w-0">
                <Label>Tipo</Label>
                <Select value={tipo} onValueChange={(v) => setTipo(v as TipoManual)}>
                  <SelectTrigger className="min-w-0 [&>span]:truncate">
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {TIPOS.map((t) => (
                      <SelectItem key={t.valor} value={t.valor}>
                        {rotuloTipoMovimentacao(t.valor)}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </div>
              <div className="space-y-1.5 min-w-0">
                <Label>Local</Label>
                <Select value={local} onValueChange={setLocal}>
                  <SelectTrigger className="min-w-0 [&>span]:truncate">
                    <SelectValue placeholder="Escolha o local" />
                  </SelectTrigger>
                  <SelectContent>
                    {(locais.data ?? []).map((l) => {
                      const s = (saldos.data ?? []).find((x) => x.local_id === l.id)?.quantidade_disponivel ?? 0;
                      return (
                        <SelectItem key={l.id} value={l.id}>
                          {l.nome} · {formatarQtd(s)}
                        </SelectItem>
                      );
                    })}
                  </SelectContent>
                </Select>
              </div>
            </div>
            <p className="text-xs text-slate-500">{TIPOS.find((t) => t.valor === tipo)?.ajuda}</p>

            <div className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] gap-3">
              <div className="space-y-1.5 min-w-0">
                <Label htmlFor="mov-qtd">Quantidade ({unidade})</Label>
                <Input id="mov-qtd" inputMode="decimal" value={quantidade} onChange={(e) => setQuantidade(e.target.value)} placeholder="0" />
              </div>
              {tipo === "ENTRADA" && (
                <div className="space-y-1.5 min-w-0">
                  <Label htmlFor="mov-custo">Custo unitário (R$, opcional)</Label>
                  <Input id="mov-custo" inputMode="decimal" value={custo} onChange={(e) => setCusto(e.target.value)} placeholder="0,00" />
                </div>
              )}
            </div>
            {local && qtd > 0 && !erro && (
              <p className="text-xs text-slate-500">
                Saldo no local: {formatarQtd(saldoLocal)} → {formatarQtd(saida ? saldoLocal - qtd : saldoLocal + qtd)}
                {tipo === "ENTRADA" && custoUnit ? ` · total ${formatarMoeda(qtd * custoUnit)}` : ""}
              </p>
            )}
            {erro && <p className="text-xs text-red-700">{erro}</p>}

            <div className="space-y-1.5">
              <Label htmlFor="mov-doc">Documento / referência (opcional)</Label>
              <Input id="mov-doc" maxLength={80} value={documento} onChange={(e) => setDocumento(e.target.value)} />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="mov-motivo">{ajuste ? "Motivo (obrigatório)" : "Observação (opcional)"}</Label>
              <Textarea id="mov-motivo" rows={2} maxLength={500} value={motivo} onChange={(e) => setMotivo(e.target.value)} />
              {ajuste && faltaMotivo && motivo.length > 0 && <p className="text-xs text-red-700">Descreva o motivo (mínimo 5 caracteres).</p>}
            </div>
          </div>
        )}

        <DialogFooter>
          <Button variant="outline" onClick={fechar} disabled={mov.isPending}>
            Cancelar
          </Button>
          <Button onClick={salvar} disabled={!podeSalvar}>
            {mov.isPending && <Loader2 className="w-4 h-4 mr-2 animate-spin" />} Registrar
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
