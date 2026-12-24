import { useEffect, useState } from "react";
import { useSearchParams } from "react-router-dom";
import { History, PackageOpen } from "lucide-react";
import AppLayout from "@/shared/components/layout/AppLayout";
import { EntradaNfForm } from "@/features/entrada-nf-registrar";
import { HistoricoEntradas } from "@/widgets/entradas-historico";

type Aba = "receber" | "historico";

const ABAS: { id: Aba; rotulo: string; icone: typeof PackageOpen; cor: string }[] = [
  { id: "receber", rotulo: "Nova entrada", icone: PackageOpen, cor: "text-emerald-700" },
  { id: "historico", rotulo: "Histórico", icone: History, cor: "text-indigo-700" },
];

/**
 * Recebimento de mercadorias (NF-e): entrada atômica com vínculo à ordem de
 * compra e histórico paginado. Atalhos: ?pedido=<id> (Compras) e ?busca=<nº> (Financeiro).
 */
export default function EntradasPage() {
  const [params, setParams] = useSearchParams();
  // Lidos uma vez na abertura; a URL é limpa para voltar/atualizar não repetir o atalho
  const [atalho] = useState(() => ({ pedido: params.get("pedido"), busca: params.get("busca") }));
  const [aba, setAba] = useState<Aba>(atalho.busca && !atalho.pedido ? "historico" : "receber");

  useEffect(() => {
    if (params.has("pedido") || params.has("busca")) setParams({}, { replace: true });
  }, [params, setParams]);

  return (
    <AppLayout>
      <div className="space-y-6 max-w-[1400px] mx-auto mb-12">
        <div className="flex flex-col md:flex-row md:items-end justify-between gap-4 border-b border-slate-200 pb-4">
          <h1 className="text-2xl font-black flex items-center gap-2 text-slate-800">
            <PackageOpen className="w-6 h-6 text-emerald-600" /> Recebimento (NF-e)
          </h1>
          <div className="flex flex-wrap bg-slate-100 p-1 rounded-lg">
            {ABAS.map((a) => (
              <button
                key={a.id}
                type="button"
                onClick={() => setAba(a.id)}
                className={`px-4 py-2 text-sm font-semibold rounded-md transition-colors flex items-center gap-2 ${
                  aba === a.id ? `bg-white shadow-sm ${a.cor}` : "text-slate-600"
                }`}
              >
                <a.icone className="w-4 h-4" /> {a.rotulo}
              </button>
            ))}
          </div>
        </div>

        {/* O formulário fica montado ao trocar de aba (rascunho também fica na sessão) */}
        <div className={aba === "receber" ? "" : "hidden"}>
          <EntradaNfForm pedidoInicialId={atalho.pedido} onVerHistorico={() => setAba("historico")} />
        </div>
        {aba === "historico" && <HistoricoEntradas buscaInicial={atalho.busca} />}
      </div>
    </AppLayout>
  );
}
