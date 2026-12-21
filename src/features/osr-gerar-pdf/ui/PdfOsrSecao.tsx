import { useMemo } from "react";
import { AlertTriangle, ExternalLink, FileText, History, Info, Loader2, Lock } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarDataHora } from "@/shared/lib/format";
import { buscarVersoesPdf, VIA_PDF_LABEL, type OsrPdfVersao, type ViaPdfOsr } from "@/entities/osr";
import { useGerarPdfOsr } from "../model/useGerarPdfOsr";
import { EVENTO_WEBHOOK_PDF_OSR } from "../api/gerarPdfOsr";
import { situacaoComprovante, type OrdemComItens } from "../model/comprovante";

interface Props {
  /** OSR com os itens (status): o comprovante depende dos itens concluídos ou descartados. */
  ordem: OrdemComItens;
  /** Administrador ou acesso financeiro: única condição para ver e gerar a Via Gerencial. */
  podeVerCustos: boolean;
}

interface ViaLinha {
  via: ViaPdfOsr;
  arquivo: string | null;
  geradoEm: string | null;
  /** Motivo de a via ainda não poder ser gerada. */
  bloqueio?: string;
  /** Aviso discreto abaixo da descrição (ex.: entrega parcial). */
  aviso?: string;
}

/** PDF da OSR em três vias (Edge Function osr-n8n → n8n + Gotenberg), com o histórico de versões. */
export function PdfOsrSecao({ ordem, podeVerCustos }: Props) {
  const { semGatilho, gerarVia, gerando, abrirArquivo } = useGerarPdfOsr(ordem.id);
  const comprovante = situacaoComprovante(ordem);

  const vias: ViaLinha[] = [
    { via: "OPERACIONAL", arquivo: ordem.pdf_url, geradoEm: ordem.pdf_gerado_em },
    ...(podeVerCustos
      ? [{ via: "GERENCIAL" as const, arquivo: ordem.pdf_gerencial_url, geradoEm: ordem.pdf_gerencial_gerado_em }]
      : []),
    {
      via: "COMPROVANTE_ENTREGA",
      arquivo: ordem.pdf_comprovante_url,
      geradoEm: ordem.pdf_comprovante_gerado_em,
      bloqueio: comprovante.bloqueio,
      aviso:
        !comprovante.bloqueio && comprovante.parcial
          ? `Entrega parcial: incluirá apenas os itens já concluídos ou descartados (${comprovante.prontos} de ${comprovante.total}).`
          : undefined,
    },
  ];

  return (
    <div className="bg-white border rounded-xl p-3 sm:p-4 space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="text-xs font-black uppercase text-slate-500 flex items-center gap-2">
          <FileText className="w-4 h-4" /> PDF da OSR
        </h3>
        {ordem.pdf_versao > 0 && (
          <span className="text-[11px] text-slate-500">
            {ordem.pdf_versao} {ordem.pdf_versao === 1 ? "PDF gerado" : "PDFs gerados"} (todas as vias)
          </span>
        )}
      </div>

      {semGatilho && (
        <div role="alert" className="text-xs bg-amber-50 border border-amber-200 rounded-lg p-3 text-amber-900 space-y-1">
          <p className="font-bold flex items-center gap-1.5">
            <AlertTriangle className="w-4 h-4 shrink-0" /> Geração de PDF ainda não configurada
          </p>
          <p>
            Um administrador precisa cadastrar um gatilho ativo com o evento{" "}
            <code className="font-mono bg-amber-100 px-1 rounded">{EVENTO_WEBHOOK_PDF_OSR}</code> e a URL do webhook do
            n8n em Configurações &gt; Gatilhos e Webhooks.
          </p>
        </div>
      )}

      <div className="divide-y">
        {vias.map(({ via, arquivo, geradoEm, bloqueio, aviso }) => (
          <div key={via} className="py-2 first:pt-0 last:pb-0 flex flex-wrap items-center justify-between gap-2">
            <div className="min-w-0">
              <p className="text-sm font-bold text-slate-800">{VIA_PDF_LABEL[via]}</p>
              {aviso && (
                <p className="text-[11px] text-amber-700 flex items-start gap-1 mt-0.5">
                  <Info className="w-3 h-3 shrink-0 mt-0.5" /> {aviso}
                </p>
              )}
              {arquivo ? (
                <button
                  type="button"
                  onClick={() => abrirArquivo(arquivo)}
                  className="text-[11px] font-semibold text-indigo-700 hover:underline inline-flex items-center gap-1 mt-0.5"
                >
                  <ExternalLink className="w-3 h-3" /> Último PDF{geradoEm ? ` · ${formatarDataHora(geradoEm)}` : ""}
                </button>
              ) : (
                <p className="text-[11px] text-slate-400 mt-0.5">{bloqueio ?? "Nenhum PDF gerado ainda."}</p>
              )}
              {arquivo && bloqueio && <p className="text-[11px] text-slate-400">{bloqueio}</p>}
            </div>
            <Button
              size="sm"
              variant={via === "OPERACIONAL" ? "default" : "outline"}
              disabled={gerando !== null || !!bloqueio}
              title={bloqueio}
              onClick={() => gerarVia(via)}
              className="gap-1.5 shrink-0"
            >
              {gerando === via ? <Loader2 className="w-4 h-4 animate-spin" /> : <FileText className="w-4 h-4" />}
              {arquivo ? "Gerar nova versão" : "Gerar PDF"}
            </Button>
          </div>
        ))}
      </div>

      {!podeVerCustos && (
        <p className="text-[11px] text-slate-400 flex items-center gap-1">
          <Lock className="w-3 h-3" /> A Via Gerencial (com custos) é restrita a administrador ou acesso financeiro.
        </p>
      )}

      {ordem.pdf_versao > 0 && (
        <HistoricoVersoes ordemId={ordem.id} versaoAtual={ordem.pdf_versao} onAbrir={abrirArquivo} />
      )}
    </div>
  );
}

function HistoricoVersoes({
  ordemId,
  versaoAtual,
  onAbrir,
}: {
  ordemId: string;
  versaoAtual: number;
  onAbrir: (arquivo: string) => void;
}) {
  const fetcher = useMemo(() => buscarVersoesPdf(ordemId), [ordemId]);
  // versaoAtual na chave: recarrega quando um PDF novo é gerado
  const busca = usePaginatedSearch<OsrPdfVersao>({ queryKey: ["osr", "pdf-versoes", ordemId, versaoAtual], fetcher });

  return (
    <details className="group rounded-lg border bg-slate-50">
      <summary className="cursor-pointer select-none px-3 py-2 text-[11px] font-bold uppercase text-slate-500 flex items-center gap-1.5">
        <History className="w-3.5 h-3.5" /> Histórico de versões
        {busca.carregando && <Loader2 className="w-3 h-3 animate-spin" />}
      </summary>
      <div className="px-3 pb-3 space-y-2">
        {busca.rows.length === 0 ? (
          <p className="text-[11px] text-slate-400">{busca.carregando ? "Carregando..." : "Nenhuma versão registrada."}</p>
        ) : (
          <ul className="divide-y text-xs">
            {busca.rows.map((v) => (
              <li key={v.id} className="py-1.5 flex flex-wrap items-center justify-between gap-2">
                <span className="min-w-0">
                  <strong className="font-mono">v{v.versao}</strong> · {VIA_PDF_LABEL[v.via] ?? v.via} ·{" "}
                  {formatarDataHora(v.gerado_em)}
                  {v.gerado_por && <span className="text-slate-400"> · {v.gerado_por}</span>}
                </span>
                {v.removido_em ? (
                  <span className="text-[11px] text-slate-400" title={v.removido_motivo ?? undefined}>
                    Arquivo removido pela retenção
                  </span>
                ) : (
                  <button
                    type="button"
                    onClick={() => onAbrir(v.storage_path)}
                    className="text-[11px] font-semibold text-indigo-700 hover:underline inline-flex items-center gap-1"
                  >
                    <ExternalLink className="w-3 h-3" /> Abrir
                  </button>
                )}
              </li>
            ))}
          </ul>
        )}
        {busca.total > 0 && (
          <div className="flex items-center justify-between text-[11px] text-slate-500">
            <span>
              Página {busca.pagina + 1} de {busca.totalPaginas} · {busca.total} versão(ões)
            </span>
            <div className="flex gap-2">
              <Button
                variant="outline"
                size="sm"
                className="h-7 text-[11px]"
                onClick={busca.paginaAnterior}
                disabled={busca.pagina === 0 || busca.carregando}
              >
                Anterior
              </Button>
              <Button
                variant="outline"
                size="sm"
                className="h-7 text-[11px]"
                onClick={busca.proximaPagina}
                disabled={busca.pagina >= busca.totalPaginas - 1 || busca.carregando}
              >
                Próxima
              </Button>
            </div>
          </div>
        )}
      </div>
    </details>
  );
}
