import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { ErroFuncao } from "@/shared/lib/supabase/funcoes";
import { abrirAbaAguardando } from "@/shared/lib/navegador";
import { linkArquivoOsr, VIA_PDF_LABEL, type ViaPdfOsr } from "@/entities/osr";
import { CODIGO_WEBHOOK_NAO_CONFIGURADO, gerarPdfOsr } from "../api/gerarPdfOsr";

export function useGerarPdfOsr(ordemId: string) {
  const qc = useQueryClient();
  /** A Edge Function informou que não há gatilho "osr_gerar_pdf" ativo. */
  const [semGatilho, setSemGatilho] = useState(false);

  const gerar = useMutation({
    mutationFn: ({ via }: { via: ViaPdfOsr; aba: Window | null }) => gerarPdfOsr(ordemId, via),
    onSuccess: (r, { via, aba }) => {
      setSemGatilho(false);
      if (aba) aba.location.href = r.url;
      else window.open(r.url, "_blank");
      toast({
        title: `PDF gerado: ${VIA_PDF_LABEL[via]}`,
        description: `PDF versão ${r.versao} aberto em nova aba.${r.removidos > 0 ? ` ${r.removidos} versão(ões) antiga(s) removida(s).` : ""}`,
      });
      qc.invalidateQueries({ queryKey: ["osr"] });
    },
    onError: (e, { via, aba }) => {
      aba?.close();
      if (e instanceof ErroFuncao && e.codigo === CODIGO_WEBHOOK_NAO_CONFIGURADO) setSemGatilho(true);
      toast({ title: `Não foi possível gerar: ${VIA_PDF_LABEL[via]}`, description: mensagemErro(e), variant: "destructive" });
    },
  });

  /** Chame direto no clique: a aba é aberta antes da espera para não ser bloqueada. */
  const gerarVia = (via: ViaPdfOsr) => gerar.mutate({ via, aba: abrirAbaAguardando(`Gerando ${VIA_PDF_LABEL[via]}`) });

  /** Abre um PDF do histórico (URL assinada temporária). */
  const abrirArquivo = async (arquivo: string) => {
    const aba = abrirAbaAguardando("Abrindo PDF");
    try {
      const link = await linkArquivoOsr(arquivo);
      if (aba) aba.location.href = link;
      else window.open(link, "_blank");
    } catch (e) {
      aba?.close();
      toast({ title: "Não foi possível abrir o PDF", description: mensagemErro(e), variant: "destructive" });
    }
  };

  return {
    semGatilho,
    gerarVia,
    gerando: gerar.isPending ? (gerar.variables?.via ?? null) : null,
    abrirArquivo,
  };
}
