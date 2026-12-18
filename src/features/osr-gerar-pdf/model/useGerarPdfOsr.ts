import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { abrirAbaAguardando } from "@/shared/lib/n8n";
import { linkArquivoOsr, VIA_PDF_LABEL, type ViaPdfOsr } from "@/entities/osr";
import { gerarPdfOsr, obterWebhookPdfOsr } from "../api/gerarPdfOsr";

export function useGerarPdfOsr(ordemId: string) {
  const qc = useQueryClient();

  const webhook = useQuery({
    queryKey: ["osr", "pdf", "webhook"],
    queryFn: obterWebhookPdfOsr,
    staleTime: 5 * 60_000,
  });

  const gerar = useMutation({
    mutationFn: async ({ via }: { via: ViaPdfOsr; aba: Window | null }) => {
      if (!webhook.data) throw new Error("Webhook do PDF não configurado.");
      const gerado = await gerarPdfOsr(ordemId, via, webhook.data);
      const link = await linkArquivoOsr(gerado.arquivo);
      return { ...gerado, link };
    },
    onSuccess: (r, { via, aba }) => {
      if (aba) aba.location.href = r.link;
      else window.open(r.link, "_blank");
      toast({ title: `${VIA_PDF_LABEL[via]} gerada`, description: `PDF versão ${r.versao} aberto em nova aba.` });
      qc.invalidateQueries({ queryKey: ["osr"] });
    },
    onError: (e, { via, aba }) => {
      aba?.close();
      toast({ title: `Não foi possível gerar a ${VIA_PDF_LABEL[via]}`, description: mensagemErro(e), variant: "destructive" });
    },
  });

  /** Chame direto no clique: a aba é aberta antes da espera para não ser bloqueada. */
  const gerarVia = (via: ViaPdfOsr) => gerar.mutate({ via, aba: abrirAbaAguardando(`Gerando ${VIA_PDF_LABEL[via]}`) });

  /** Abre o último PDF de uma via (URL assinada temporária). */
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
    webhookCarregando: webhook.isLoading,
    webhookConfigurado: !!webhook.data,
    gerarVia,
    gerando: gerar.isPending ? gerar.variables?.via ?? null : null,
    abrirArquivo,
  };
}
