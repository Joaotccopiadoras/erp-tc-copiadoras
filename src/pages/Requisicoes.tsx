import { useState } from "react";
import { ClipboardList, Package, Plus } from "lucide-react";
import AppLayout from "@/shared/components/layout/AppLayout";
import { NovaRequisicaoForm } from "@/features/req-nova";
import { RequisicoesPainel } from "@/widgets/requisicoes-painel";

type Aba = "painel" | "nova";

/** Requisições Internas: painel do estoquista (decisões) e formulário do colaborador. */
export default function Requisicoes() {
  const [aba, setAba] = useState<Aba>("painel");

  return (
    <AppLayout>
      <div className="space-y-6 max-w-6xl mx-auto mb-12">
        <div className="flex flex-col md:flex-row md:items-end justify-between gap-4 border-b border-slate-200 pb-4">
          <div>
            <h1 className="text-2xl font-bold flex items-center gap-2 text-slate-800">
              <ClipboardList className="w-6 h-6 text-indigo-600" /> Requisições Internas
            </h1>
            <p className="text-slate-500">Solicitação de materiais, ferramentas e insumos para os setores.</p>
          </div>
          <div className="flex bg-slate-100 p-1 rounded-lg w-fit">
            <button
              type="button"
              onClick={() => setAba("painel")}
              className={`px-4 py-2 text-sm font-semibold rounded-md transition-colors flex items-center gap-2 ${
                aba === "painel" ? "bg-white shadow-sm text-indigo-700" : "text-slate-600 hover:text-slate-900"
              }`}
            >
              <Package className="w-4 h-4" /> Painel do Estoquista
            </button>
            <button
              type="button"
              onClick={() => setAba("nova")}
              className={`px-4 py-2 text-sm font-semibold rounded-md transition-colors flex items-center gap-2 ${
                aba === "nova" ? "bg-white shadow-sm text-emerald-700" : "text-slate-600 hover:text-slate-900"
              }`}
            >
              <Plus className="w-4 h-4" /> Nova Solicitação
            </button>
          </div>
        </div>

        {aba === "nova" ? <NovaRequisicaoForm onEnviada={() => setAba("painel")} /> : <RequisicoesPainel />}
      </div>
    </AppLayout>
  );
}
