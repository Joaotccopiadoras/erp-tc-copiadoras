import { useMemo } from "react";
import { FileCheck2, History, Loader2, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarDataHora } from "@/shared/lib/format";
import { buscarNotificacoesOsr, type OsrNotificacao } from "@/entities/osr";
import { chaveNotificacoes, seloEnvio } from "../model/notificacao";
import { SeloEnvio } from "./SeloEnvio";

/** Histórico de envios de e-mail da OSR: 15 por página, busca por e-mail ou status no servidor. */
export function HistoricoNotificacoes({ ordemId }: { ordemId: string }) {
  const fetcher = useMemo(() => buscarNotificacoesOsr(ordemId), [ordemId]);
  const busca = usePaginatedSearch<OsrNotificacao>({
    queryKey: [...chaveNotificacoes(ordemId), "historico"],
    fetcher,
  });

  return (
    <section className="rounded-lg border border-slate-200 overflow-hidden">
      <header className="px-3 py-2 bg-slate-50 border-b flex flex-wrap items-center justify-between gap-2">
        <h4 className="text-xs font-bold uppercase text-slate-600 flex items-center gap-1.5">
          <History className="w-3.5 h-3.5" /> Histórico de envios
          <span className="font-mono text-slate-500 flex items-center gap-1">
            {busca.carregando && <Loader2 className="w-3 h-3 animate-spin" />}
            {busca.total}
          </span>
        </h4>
        <div className="relative w-full sm:w-64">
          <Search className="absolute left-2.5 top-2 h-3.5 w-3.5 text-slate-400" />
          <Input
            value={busca.termo}
            onChange={(e) => busca.setTermo(e.target.value)}
            placeholder="E-mail ou status (Enviado, Falha)..."
            className="h-8 pl-8 text-xs bg-white"
          />
        </div>
      </header>

      {busca.erro ? (
        <p className="p-3 text-xs text-red-600">Erro ao carregar o histórico: {busca.erro.message}</p>
      ) : busca.rows.length === 0 ? (
        <p className="p-4 text-center text-xs text-slate-400">
          {busca.carregando ? "Carregando..." : busca.termo ? "Nenhum envio encontrado." : "Nenhum e-mail enviado ainda."}
        </p>
      ) : (
        <ul className="divide-y">
          {busca.rows.map((n) => (
            <li key={n.id} className="px-3 py-2 text-xs space-y-1">
              <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                <SeloEnvio {...seloEnvio(n)} />
                <span className="font-semibold text-slate-800 break-all">{n.email_destinatario}</span>
                {n.texto_editado && <span className="text-[10px] text-slate-500">texto editado</span>}
                {n.incluir_comprovante && (
                  <span className="inline-flex items-center gap-1 text-[10px] text-violet-700">
                    <FileCheck2 className="w-3 h-3" /> com comprovante
                  </span>
                )}
                <span className="ml-auto text-slate-500 whitespace-nowrap">
                  {formatarDataHora(n.enviado_em ?? n.criado_em)}
                </span>
              </div>
              <p className="text-slate-500">
                Por {n.enviado_por ?? "—"}
                {n.reenvio_motivo && <> · Reenvio: {n.reenvio_motivo}</>}
              </p>
              {n.status_envio === "FALHA" && n.erro && (
                <p className="text-red-700 bg-red-50 border border-red-100 rounded px-2 py-1">{n.erro}</p>
              )}
              <details className="group">
                <summary className="cursor-pointer text-indigo-700 hover:underline select-none">Ver texto enviado</summary>
                <div className="mt-1 rounded border bg-slate-50 p-2">
                  <p className="font-semibold text-slate-700">{n.assunto}</p>
                  <p className="mt-1 whitespace-pre-wrap break-words text-slate-700">{n.texto}</p>
                </div>
              </details>
            </li>
          ))}
        </ul>
      )}

      <footer className="px-3 py-2 border-t flex items-center justify-between text-[11px] text-slate-500">
        <span>
          Página {busca.pagina + 1} de {busca.totalPaginas} · {busca.total} envio(s)
        </span>
        <div className="flex gap-2">
          <Button
            variant="outline"
            size="sm"
            className="h-7 text-[11px]"
            disabled={busca.pagina === 0 || busca.carregando}
            onClick={busca.paginaAnterior}
          >
            Anterior
          </Button>
          <Button
            variant="outline"
            size="sm"
            className="h-7 text-[11px]"
            disabled={busca.pagina >= busca.totalPaginas - 1 || busca.carregando}
            onClick={busca.proximaPagina}
          >
            Próxima
          </Button>
        </div>
      </footer>
    </section>
  );
}
