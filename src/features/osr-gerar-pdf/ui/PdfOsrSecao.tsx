import { AlertTriangle, ExternalLink, FileText, Loader2, Lock } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { formatarDataHora } from "@/shared/lib/format";
import { VIA_PDF_LABEL, type OsrOrdem, type ViaPdfOsr } from "@/entities/osr";
import { useGerarPdfOsr } from "../model/useGerarPdfOsr";
import { EVENTO_WEBHOOK_PDF_OSR, VARIAVEL_WEBHOOK_PDF_OSR } from "../api/gerarPdfOsr";

interface Props {
  ordem: OsrOrdem;
  /** Administrador ou acesso financeiro: única condição para ver e gerar a Via Gerencial. */
  podeVerCustos: boolean;
}

const DESCRICAO_VIA: Record<ViaPdfOsr, string> = {
  OPERACIONAL: "Para a bancada e o cliente: sem nenhum valor de custo.",
  GERENCIAL: "Com custos de insumos, mão de obra e oportunidade.",
};

/** PDF da OSR em duas vias (n8n + Gotenberg) com o último arquivo gerado de cada via. */
export function PdfOsrSecao({ ordem, podeVerCustos }: Props) {
  const { webhookCarregando, webhookConfigurado, gerarVia, gerando, abrirArquivo } = useGerarPdfOsr(ordem.id);

  const vias: { via: ViaPdfOsr; arquivo: string | null; geradoEm: string | null }[] = [
    { via: "OPERACIONAL", arquivo: ordem.pdf_url, geradoEm: ordem.pdf_gerado_em },
    ...(podeVerCustos
      ? [{ via: "GERENCIAL" as const, arquivo: ordem.pdf_gerencial_url, geradoEm: ordem.pdf_gerencial_gerado_em }]
      : []),
  ];

  return (
    <div className="bg-white border rounded-xl p-3 sm:p-4 space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="text-xs font-black uppercase text-slate-500 flex items-center gap-2">
          <FileText className="w-4 h-4" /> PDF da OSR
        </h3>
        {ordem.pdf_versao > 0 && (
          <span className="text-[11px] text-slate-500">
            {ordem.pdf_versao} {ordem.pdf_versao === 1 ? "PDF gerado" : "PDFs gerados"} (as duas vias)
          </span>
        )}
      </div>

      {!webhookCarregando && !webhookConfigurado && (
        <div role="alert" className="text-xs bg-amber-50 border border-amber-200 rounded-lg p-3 text-amber-900 space-y-1">
          <p className="font-bold flex items-center gap-1.5">
            <AlertTriangle className="w-4 h-4 shrink-0" /> Geração de PDF ainda não configurada
          </p>
          <p>
            Defina <code className="font-mono bg-amber-100 px-1 rounded">{VARIAVEL_WEBHOOK_PDF_OSR}</code> no arquivo{" "}
            <code className="font-mono bg-amber-100 px-1 rounded">.env</code> com a URL do webhook do n8n e reinicie o
            sistema, ou cadastre um gatilho ativo com o evento{" "}
            <code className="font-mono bg-amber-100 px-1 rounded">{EVENTO_WEBHOOK_PDF_OSR}</code> em Configurações &gt;
            Gatilhos.
          </p>
        </div>
      )}

      <div className="divide-y">
        {vias.map(({ via, arquivo, geradoEm }) => (
          <div key={via} className="py-2 first:pt-0 last:pb-0 flex flex-wrap items-center justify-between gap-2">
            <div className="min-w-0">
              <p className="text-sm font-bold text-slate-800">{VIA_PDF_LABEL[via]}</p>
              <p className="text-[11px] text-slate-500">{DESCRICAO_VIA[via]}</p>
              {arquivo ? (
                <button
                  type="button"
                  onClick={() => abrirArquivo(arquivo)}
                  className="text-[11px] font-semibold text-indigo-700 hover:underline inline-flex items-center gap-1 mt-0.5"
                >
                  <ExternalLink className="w-3 h-3" /> Último PDF{geradoEm ? ` · ${formatarDataHora(geradoEm)}` : ""}
                </button>
              ) : (
                <p className="text-[11px] text-slate-400 mt-0.5">Nenhum PDF gerado ainda.</p>
              )}
            </div>
            <Button
              size="sm"
              variant={via === "GERENCIAL" ? "outline" : "default"}
              disabled={!webhookConfigurado || gerando !== null}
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
    </div>
  );
}
