import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { MIN_MOTIVO_CONDENACAO, enviarAnexo } from "@/entities/osr";
import { condenarTriagem, type CondenarTriagemParams } from "../api/condenarTriagem";

interface EnviarLaudoParams {
  ordemId: string;
  tenantId: string;
  itemId: string;
  arquivos: File[];
  exibirParaCliente: boolean;
}

export function useCondenarTriagem() {
  const qc = useQueryClient();

  /** Envia as fotos do laudo (categoria LAUDO_DESCARTE) em sequência. */
  const enviarLaudo = useMutation({
    mutationFn: async ({ arquivos, ...base }: EnviarLaudoParams) => {
      const falhas: string[] = [];
      let enviados = 0;
      for (const arquivo of arquivos) {
        try {
          await enviarAnexo({ ...base, arquivo, legenda: "Laudo de descarte", categoria: "LAUDO_DESCARTE" });
          enviados++;
        } catch (e) {
          falhas.push(`${arquivo.name}: ${mensagemErro(e)}`);
        }
      }
      return { enviados, falhas };
    },
    onSuccess: ({ enviados, falhas }) => {
      if (enviados > 0) toast({ title: enviados === 1 ? "Foto do laudo anexada" : `${enviados} fotos do laudo anexadas` });
      if (falhas.length > 0)
        toast({ title: "Algumas fotos não foram enviadas", description: falhas.join(" · "), variant: "destructive" });
      qc.invalidateQueries({ queryKey: ["osr", "anexos"] });
    },
    onError: (e) => toast({ title: "Não foi possível enviar", description: mensagemErro(e), variant: "destructive" }),
  });

  const condenar = useMutation({
    mutationFn: async (p: CondenarTriagemParams) => {
      if (p.motivo.trim().length < MIN_MOTIVO_CONDENACAO) {
        throw new Error(`Informe o motivo da condenação (mínimo de ${MIN_MOTIVO_CONDENACAO} caracteres).`);
      }
      return condenarTriagem(p);
    },
    onSuccess: () => {
      toast({
        title: "Item condenado na triagem",
        description: "Item e ativo descartados para reciclagem, sem cobrança de mão de obra.",
      });
      qc.invalidateQueries({ queryKey: ["osr"] });
    },
    onError: (e) => toast({ title: "Não foi possível condenar o item", description: mensagemErro(e), variant: "destructive" }),
  });

  return { enviarLaudo, condenar };
}
