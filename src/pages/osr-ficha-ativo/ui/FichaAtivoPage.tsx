import { useState } from "react";
import { Link, useParams } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { ArrowLeft, Loader2, Recycle, SearchX } from "lucide-react";
import AppLayout from "@/shared/components/layout/AppLayout";
import { Button } from "@/shared/components/ui/button";
import { buscarAtivoPorNumeroSerie } from "@/entities/osr";
import { FichaAtivo } from "@/widgets/osr-historico-ativo";
import { OsrDetalhe } from "@/widgets/osr-detalhe-ordem";

/** /recondicionamento/ativo/:numeroSerie — aberta pelo QR Code da etiqueta térmica. */
export default function FichaAtivoPage() {
  const { numeroSerie = "" } = useParams();
  const [ordemAbertaId, setOrdemAbertaId] = useState<string | null>(null);

  const { data: ativo, isLoading, error } = useQuery({
    queryKey: ["osr", "ativo", "numero-serie", numeroSerie],
    queryFn: () => buscarAtivoPorNumeroSerie(numeroSerie),
  });

  return (
    <AppLayout>
      <div className="max-w-5xl mx-auto mb-12 space-y-4">
        <div className="flex items-center justify-between gap-2">
          <h1 className="text-lg sm:text-2xl font-bold flex items-center gap-2 text-slate-800">
            <Recycle className="w-5 h-5 sm:w-6 sm:h-6 text-emerald-600" /> Ficha do ativo
          </h1>
          <Button asChild variant="outline" className="h-10 gap-2 shrink-0">
            <Link to="/recondicionamento">
              <ArrowLeft className="w-4 h-4" /> Recondicionamento
            </Link>
          </Button>
        </div>

        {isLoading && <Loader2 className="w-6 h-6 animate-spin mx-auto mt-10 text-slate-400" />}
        {error && (
          <p className="text-sm bg-red-50 border border-red-200 text-red-700 rounded-xl p-4">
            Erro ao carregar o ativo: {(error as Error).message}
          </p>
        )}
        {!isLoading && !error && !ativo && (
          <div className="bg-white border rounded-xl p-8 text-center space-y-2">
            <SearchX className="w-10 h-10 mx-auto text-slate-300" />
            <p className="font-bold text-slate-700">Ativo não encontrado</p>
            <p className="text-sm text-slate-500">
              Nenhum ativo com o nº de série <span className="font-mono font-bold">{numeroSerie}</span> nesta empresa.
            </p>
          </div>
        )}
        {ativo && <FichaAtivo ativoId={ativo.id} onAbrirOrdem={setOrdemAbertaId} />}
      </div>

      {ordemAbertaId && <OsrDetalhe ordemId={ordemAbertaId} onFechar={() => setOrdemAbertaId(null)} />}
    </AppLayout>
  );
}
