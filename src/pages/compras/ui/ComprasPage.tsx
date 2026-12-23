import { useEffect, useState } from "react";
import { useNavigate, useSearchParams } from "react-router-dom";
import { PackageSearch, ShoppingCart } from "lucide-react";
import AppLayout from "@/shared/components/layout/AppLayout";
import { AssistenteReposicao } from "@/features/pedido-compra-reposicao";
import { OrdemCompraDetalhe } from "@/widgets/ordem-compra-detalhe";
import { OrdensCompraLista } from "@/widgets/ordens-compra";

type Aba = "ordens" | "reposicao";
type Tela = { modo: "lista" } | { modo: "ordem"; pedidoId: string | null };

const ABAS: { id: Aba; rotulo: string; icone: typeof ShoppingCart; cor: string }[] = [
  { id: "ordens", rotulo: "Ordens de compra", icone: ShoppingCart, cor: "text-indigo-700" },
  { id: "reposicao", rotulo: "Assistente de Reposição", icone: PackageSearch, cor: "text-emerald-700" },
];

/** Compras: ordens de compra (rascunho → enviado → recebido pela NF) e assistente de reposição. */
export default function ComprasPage() {
  const navigate = useNavigate();
  // Atalho vindo de outras telas: ?pedido=<id> abre a ordem
  const [params, setParams] = useSearchParams();
  const [aba, setAba] = useState<Aba>("ordens");
  const [tela, setTela] = useState<Tela>(() =>
    params.get("pedido") ? { modo: "ordem", pedidoId: params.get("pedido") } : { modo: "lista" },
  );

  useEffect(() => {
    if (params.has("pedido")) setParams({}, { replace: true });
  }, [params, setParams]);

  const abrirOrdem = (pedidoId: string | null) => {
    setAba("ordens");
    setTela({ modo: "ordem", pedidoId });
  };
  // Entrada de NF com o pedido pré-carregado (tela refeita na Etapa 4C)
  const receberNf = (pedidoId: string) => navigate(`/entradasprodutos?pedido=${pedidoId}`);

  return (
    <AppLayout>
      <div className="space-y-6 max-w-[1400px] mx-auto mb-12">
        <div className="flex flex-col md:flex-row md:items-end justify-between gap-4 border-b border-slate-200 pb-4">
          <h1 className="text-2xl font-black flex items-center gap-2 text-slate-800">
            <ShoppingCart className="w-6 h-6 text-indigo-600" /> Compras
          </h1>
          <div className="flex flex-wrap bg-slate-100 p-1 rounded-lg">
            {ABAS.map((a) => (
              <button
                key={a.id}
                type="button"
                onClick={() => {
                  setAba(a.id);
                  setTela({ modo: "lista" });
                }}
                className={`px-4 py-2 text-sm font-semibold rounded-md transition-colors flex items-center gap-2 ${
                  aba === a.id ? `bg-white shadow-sm ${a.cor}` : "text-slate-600"
                }`}
              >
                <a.icone className="w-4 h-4" /> {a.rotulo}
              </button>
            ))}
          </div>
        </div>

        {aba === "reposicao" ? (
          <AssistenteReposicao onGerado={(id) => abrirOrdem(id)} />
        ) : tela.modo === "ordem" ? (
          <OrdemCompraDetalhe
            key={tela.pedidoId ?? "nova"}
            pedidoId={tela.pedidoId}
            onVoltar={() => setTela({ modo: "lista" })}
            onCriado={(id) => setTela({ modo: "ordem", pedidoId: id })}
            onReceberNf={receberNf}
          />
        ) : (
          <OrdensCompraLista onNovo={() => abrirOrdem(null)} onAbrir={(id) => abrirOrdem(id)} />
        )}
      </div>
    </AppLayout>
  );
}
