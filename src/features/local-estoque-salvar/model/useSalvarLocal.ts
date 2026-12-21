import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { salvarLocal, type LocalEstoqueForm } from "../api/salvarLocal";

/** Mesmas regras dos CHECKs de log_locais_estoque. */
export function validarLocal(form: LocalEstoqueForm): string | null {
  const nome = form.nome.trim();
  if (!nome) return "Informe o nome do local.";
  if (nome.length > 80) return "O nome pode ter no máximo 80 caracteres.";
  const codigo = form.codigo.trim().toUpperCase();
  if (codigo && !/^[A-Z0-9_-]{1,30}$/.test(codigo)) {
    return "Código: até 30 caracteres, só letras sem acento, números, hífen ou sublinhado.";
  }
  return null;
}

export function useSalvarLocal() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async ({ form, id }: { form: LocalEstoqueForm; id?: string }) => {
      const erro = validarLocal(form);
      if (erro) throw new Error(erro);
      return salvarLocal(form, id);
    },
    onSuccess: (local, { id }) => {
      toast({ title: id ? "Local atualizado" : "Local criado", description: local.nome });
      queryClient.invalidateQueries({ queryKey: ["locais-estoque"] });
    },
    onError: (e) => toast({ title: "Não foi possível salvar o local", description: mensagemErro(e), variant: "destructive" }),
  });
}
