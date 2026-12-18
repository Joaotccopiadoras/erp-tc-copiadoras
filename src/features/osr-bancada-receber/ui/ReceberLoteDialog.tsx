import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Loader2, PackageOpen } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/shared/components/ui/dialog";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { formatarMoeda, parseDecimalBR } from "@/shared/lib/format";
import { buscarCustoBaseProduto } from "@/entities/produto";
import { UNIDADES_MEDIDA, UNIDADE_MEDIDA_LABEL, formatarQuantidade, type UnidadeMedida } from "@/entities/osr";
import type { RequisicaoInsumoOsr } from "@/entities/requisicao";
import { useReceberLote } from "../model/useReceberLote";

interface Props {
  requisicao: RequisicaoInsumoOsr;
  /** Gatilho customizado (padrão: botão "Receber na bancada"). */
  className?: string;
}

/**
 * Recebe na bancada uma requisição de insumo atendida, convertendo para a unidade de consumo
 * (ex.: 1 frasco = 1000 g). Custo do lote = qtd. requisitada × custo base do produto.
 */
export function ReceberLoteDialog({ requisicao, className }: Props) {
  const receber = useReceberLote();
  const [aberto, setAberto] = useState(false);
  const [quantidade, setQuantidade] = useState("");
  const [unidade, setUnidade] = useState<UnidadeMedida>("un");

  const { data: produto, isLoading } = useQuery({
    queryKey: ["osr", "bancada", "custo-base", requisicao.produto_id],
    queryFn: () => buscarCustoBaseProduto(requisicao.produto_id as string),
    enabled: aberto && !!requisicao.produto_id,
  });

  if (!requisicao.produto_id) {
    return <span className="text-[11px] text-amber-600">Item avulso (sem catálogo): não entra na bancada</span>;
  }

  const qtdConsumo = parseDecimalBR(quantidade);
  const custoLote = Number(requisicao.quantidade ?? 0) * Number(produto?.custo_base ?? 0);
  const custoUnitario = qtdConsumo > 0 ? custoLote / qtdConsumo : 0;

  const abrir = () => {
    setQuantidade(String(requisicao.quantidade ?? 1).replace(".", ","));
    setUnidade("un");
    setAberto(true);
  };

  return (
    <>
      <Button
        size="sm"
        onClick={abrir}
        className={className ?? "h-7 text-[11px] gap-1 bg-emerald-600 hover:bg-emerald-700 text-white"}
      >
        <PackageOpen className="w-3 h-3" /> Receber na bancada
      </Button>
      <Dialog open={aberto} onOpenChange={(v) => !receber.isPending && setAberto(v)}>
        <DialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>Receber insumo na bancada</DialogTitle>
            <DialogDescription>
              {requisicao.produto_texto} · {formatarQuantidade(requisicao.quantidade)} unidade(s) de estoque
              {requisicao.documento_ref && ` · ${requisicao.documento_ref}`}
            </DialogDescription>
          </DialogHeader>

          <div className="grid grid-cols-[minmax(0,1fr)_11rem] gap-2 items-end">
            <div className="space-y-1">
              <label className="text-[11px] font-bold uppercase text-slate-700">Quantidade em unidade de consumo *</label>
              <Input
                inputMode="decimal"
                value={quantidade}
                onChange={(e) => setQuantidade(e.target.value)}
                className="bg-white text-right"
                autoFocus
              />
            </div>
            <div className="space-y-1">
              <label className="text-[11px] font-bold uppercase text-slate-700">Unidade</label>
              <Select value={unidade} onValueChange={(v) => setUnidade(v as UnidadeMedida)}>
                <SelectTrigger className="bg-white">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {UNIDADES_MEDIDA.map((u) => (
                    <SelectItem key={u} value={u}>
                      {u} · {UNIDADE_MEDIDA_LABEL[u]}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
          </div>
          <p className="text-[11px] text-slate-500">
            Ex.: 1 frasco de pó de 1 kg → 1000 g. O técnico lança o consumo nessa unidade.
          </p>

          <div className="text-xs bg-slate-50 border rounded-md p-2 space-y-0.5">
            {isLoading ? (
              <Loader2 className="w-4 h-4 animate-spin text-slate-400" />
            ) : (
              <>
                <p>
                  Custo do lote: <strong>{formatarMoeda(custoLote)}</strong>{" "}
                  <span className="text-slate-500">
                    ({formatarQuantidade(requisicao.quantidade)} × {formatarMoeda(produto?.custo_base)})
                  </span>
                </p>
                <p>
                  Custo unitário: <strong>{formatarMoeda(custoUnitario)}</strong> por {unidade}
                </p>
              </>
            )}
          </div>

          <DialogFooter className="gap-2">
            <Button variant="outline" onClick={() => setAberto(false)} disabled={receber.isPending}>
              Cancelar
            </Button>
            <Button
              onClick={() =>
                receber.mutate(
                  { requisicaoId: requisicao.id, quantidadeConsumo: qtdConsumo, unidade },
                  { onSuccess: () => setAberto(false) },
                )
              }
              disabled={receber.isPending}
              className="gap-2 bg-emerald-600 hover:bg-emerald-700 text-white"
            >
              {receber.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <PackageOpen className="w-4 h-4" />}
              Receber
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}
