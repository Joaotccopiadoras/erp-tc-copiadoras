import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  classificarAnexo,
  enviarAnexo,
  excluirAnexo,
  type CategoriaAnexo,
  type EnviarAnexoInput,
  type OsrAnexo,
} from "@/entities/osr";

export function useAnexosOsr() {
  const qc = useQueryClient();
  const invalidar = () => qc.invalidateQueries({ queryKey: ["osr", "anexos"] });

  /** Envia vários arquivos em sequência; informa quantos foram e quais falharam. */
  const enviar = useMutation({
    mutationFn: async ({ arquivos, ...base }: Omit<EnviarAnexoInput, "arquivo"> & { arquivos: File[] }) => {
      const falhas: string[] = [];
      let enviados = 0;
      for (const arquivo of arquivos) {
        try {
          await enviarAnexo({ ...base, arquivo });
          enviados++;
        } catch (e) {
          falhas.push(`${arquivo.name}: ${mensagemErro(e)}`);
        }
      }
      return { enviados, falhas };
    },
    onSuccess: ({ enviados, falhas }) => {
      if (enviados > 0) toast({ title: enviados === 1 ? "Anexo enviado" : `${enviados} anexos enviados` });
      if (falhas.length > 0)
        toast({ title: "Alguns arquivos não foram enviados", description: falhas.join(" · "), variant: "destructive" });
      invalidar();
    },
    onError: (e) => toast({ title: "Não foi possível enviar", description: mensagemErro(e), variant: "destructive" }),
  });

  const excluir = useMutation({
    mutationFn: (anexo: OsrAnexo) => excluirAnexo(anexo),
    onSuccess: () => {
      toast({ title: "Anexo excluído" });
      invalidar();
    },
    onError: (e) => toast({ title: "Não foi possível excluir", description: mensagemErro(e), variant: "destructive" }),
  });

  /** Categoria e "Mostrar ao cliente" (vale também com a OSR concluída: o comprovante vem depois). */
  const classificar = useMutation({
    mutationFn: ({ id, categoria, exibirParaCliente }: { id: string; categoria: CategoriaAnexo; exibirParaCliente: boolean }) =>
      classificarAnexo(id, categoria, exibirParaCliente),
    onSuccess: () => {
      toast({ title: "Classificação do anexo salva" });
      invalidar();
    },
    onError: (e) => toast({ title: "Não foi possível salvar", description: mensagemErro(e), variant: "destructive" }),
  });

  return { enviar, excluir, classificar };
}
