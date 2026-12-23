import { useEffect, useState } from "react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { CheckCircle2, MapPin, X, ArrowLeftRight, Loader2 } from "lucide-react";
import { useToast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { listarSaldosProduto } from "@/entities/estoque";
import { movimentarEstoqueLote, type MovimentoEstoque } from "@/features/estoque-movimentar";

interface LocalInventario {
  id: string;
  nome: string;
  ativo?: boolean;
}

interface ModalInventarioProps {
  produto: { id: string; sku: string | null; nome: string; estoque_atual: number | null; unidade_medida?: string | null };
  locais: LocalInventario[];
  usuarioAtual: string;
  onClose: () => void;
  onSuccess: () => void;
}

interface ContagemLocal {
  local_id: string;
  nome: string;
  atual: number;
  contado: number;
}

const fmt = (v: number) => v.toLocaleString("pt-BR", { maximumFractionDigits: 3 });

/**
 * Balanço físico por local: a diferença entre o contado e o saldo atual de cada local vira
 * ajuste (+/−) no ledger, todos numa única transação no servidor (fn_log_movimentar_estoque_lote).
 */
export default function ModalInventario({ produto, locais, usuarioAtual, onClose, onSuccess }: ModalInventarioProps) {
  const [contagens, setContagens] = useState<ContagemLocal[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [salvando, setSalvando] = useState(false);
  const { toast } = useToast();
  const unidade = produto.unidade_medida || "un";

  useEffect(() => {
    let ativo = true;
    listarSaldosProduto(produto.id)
      .then((saldos) => {
        if (!ativo) return;
        const lista = locais
          .filter((l) => l.ativo !== false || saldos.some((s) => s.local_id === l.id && s.quantidade_disponivel !== 0))
          .map((l) => {
            const atual = saldos.find((s) => s.local_id === l.id)?.quantidade_disponivel ?? 0;
            return { local_id: l.id, nome: l.nome + (l.ativo === false ? " (inativo)" : ""), atual, contado: atual };
          });
        setContagens(lista);
      })
      .catch((e) => toast({ title: "Erro ao carregar saldos", description: mensagemErro(e), variant: "destructive" }))
      .finally(() => ativo && setCarregando(false));
    return () => {
      ativo = false;
    };
  }, [produto.id, locais, toast]);

  const atualizarContagem = (localId: string, valor: number) =>
    setContagens((prev) => prev.map((c) => (c.local_id === localId ? { ...c, contado: valor } : c)));

  const totalContado = contagens.reduce((acc, c) => acc + c.contado, 0);
  const invalido = contagens.some((c) => !Number.isFinite(c.contado) || c.contado < 0);

  const salvar = async () => {
    if (invalido) {
      toast({ title: "Contagem inválida", description: "Informe quantidades maiores ou iguais a zero.", variant: "destructive" });
      return;
    }
    const documento = "INV-" + new Date().getTime();
    const movimentos: MovimentoEstoque[] = contagens
      .filter((c) => c.contado !== c.atual)
      .map((c) => {
        const diferenca = Math.round((c.contado - c.atual) * 1000) / 1000;
        return {
          produto_id: produto.id,
          tipo: diferenca > 0 ? "AJUSTE_POSITIVO" : "AJUSTE_NEGATIVO",
          quantidade: Math.abs(diferenca),
          local_origem_id: diferenca > 0 ? null : c.local_id,
          local_destino_id: diferenca > 0 ? c.local_id : null,
          origem_modulo: "INVENTARIO",
          documento_ref: documento,
          fornecedor_cliente: "Balanço Físico",
          centro_custo: "Ajuste de Inventário",
          observacao: `Contagem de ${usuarioAtual}: ${fmt(c.atual)} → ${fmt(c.contado)} em ${c.nome}`,
        };
      });
    if (movimentos.length === 0) {
      toast({ title: "Nada a ajustar", description: "A contagem é igual ao saldo de todos os locais." });
      return;
    }

    setSalvando(true);
    try {
      await movimentarEstoqueLote(movimentos);
      toast({ title: "Inventário concluído", description: `${movimentos.length} ajuste(s) lançado(s) no estoque.` });
      onSuccess();
      onClose();
    } catch (e) {
      toast({ title: "Erro ao lançar o inventário", description: mensagemErro(e), variant: "destructive" });
    } finally {
      setSalvando(false);
    }
  };

  return (
    <div className="fixed inset-0 z-[10000] flex items-center justify-center bg-slate-900/60 backdrop-blur-sm p-4 animate-in fade-in">
      <div className="bg-white rounded-2xl border border-slate-200 shadow-lg w-full max-w-2xl overflow-hidden flex flex-col">
        <div className="p-5 border-b border-slate-100 flex justify-between items-center bg-emerald-50">
          <div>
            <h2 className="text-lg font-black text-emerald-900 flex items-center gap-2">
              <ArrowLeftRight className="w-5 h-5 text-emerald-600" /> Inventário de Estoque
            </h2>
            <p className="text-xs text-emerald-700 font-bold mt-1 uppercase tracking-widest">
              {produto.sku} - {produto.nome}
            </p>
          </div>
          <button onClick={onClose} className="p-2 text-emerald-600 hover:bg-emerald-100 rounded-full" aria-label="Fechar">
            <X className="w-5 h-5" />
          </button>
        </div>

        <div className="p-6 bg-slate-50 border-b">
          <div className="flex justify-between items-center bg-white p-4 rounded-xl border border-slate-200 shadow-sm">
            <div>
              <p className="text-xs font-bold text-slate-500 uppercase">Estoque total após o balanço</p>
              <p className="text-xs text-slate-400 mt-1 max-w-sm">
                Cada diferença vira um ajuste (+ ou −) no extrato do local; nada é sobrescrito.
              </p>
            </div>
            <div className="text-3xl font-black text-slate-800 bg-slate-100 px-6 py-2 rounded-lg border flex flex-col items-end">
              <div>
                {fmt(totalContado)} <span className="text-base font-medium text-slate-500">{unidade}</span>
              </div>
              <div className="text-[10px] text-slate-400 font-medium">
                Atual: {fmt(Number(produto.estoque_atual ?? 0))} {unidade}
              </div>
            </div>
          </div>
        </div>

        <div className="p-6 space-y-3 max-h-[50vh] overflow-y-auto">
          <h3 className="text-xs font-bold text-slate-400 uppercase tracking-widest mb-4">Contagem Física por Locais</h3>
          {carregando ? (
            <p className="text-sm text-slate-500 flex items-center gap-2">
              <Loader2 className="w-4 h-4 animate-spin" /> Carregando saldos...
            </p>
          ) : (
            contagens.map((c) => (
              <div
                key={c.local_id}
                className="flex justify-between items-center p-3 bg-white border border-slate-200 rounded-lg shadow-sm hover:border-emerald-300 transition-colors"
              >
                <div className="flex items-center gap-3">
                  <div className="bg-slate-100 p-2 rounded-lg">
                    <MapPin className="w-4 h-4 text-slate-500" />
                  </div>
                  <div>
                    <p className="font-bold text-slate-800 text-sm">{c.nome}</p>
                    <p className="text-[10px] uppercase text-slate-500">Saldo atual: {fmt(c.atual)}</p>
                  </div>
                </div>
                <div className="flex items-center gap-2">
                  <span className="text-xs font-bold text-slate-400 uppercase mr-2">Físico:</span>
                  <Input
                    type="number"
                    min={0}
                    step={unidade === "un" ? 1 : 0.001}
                    value={c.contado}
                    onChange={(e) => atualizarContagem(c.local_id, parseFloat(e.target.value) || 0)}
                    className="w-24 text-center font-bold text-emerald-700 bg-emerald-50 border-emerald-200 focus-visible:ring-emerald-500"
                  />
                </div>
              </div>
            ))
          )}
        </div>

        <div className="p-5 border-t border-slate-100 bg-white flex justify-end gap-3">
          <Button variant="outline" onClick={onClose} disabled={salvando}>
            Cancelar
          </Button>
          <Button
            onClick={salvar}
            disabled={salvando || carregando || invalido}
            className="bg-emerald-600 hover:bg-emerald-700 text-white font-bold gap-2"
          >
            {salvando ? (
              <>
                <Loader2 className="w-4 h-4 animate-spin" /> Lançando...
              </>
            ) : (
              <>
                <CheckCircle2 className="w-4 h-4" /> Confirmar Balanço
              </>
            )}
          </Button>
        </div>
      </div>
    </div>
  );
}
