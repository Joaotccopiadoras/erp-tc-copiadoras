import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { notificarCliente, type NotificarClienteInput } from "../api/notificarCliente";
import { chaveNotificacoes } from "./notificacao";

export function useNotificarCliente(ordemId: string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (input: Omit<NotificarClienteInput, "ordemId">) => notificarCliente({ ...input, ordemId }),
    onSuccess: (r) => toast({ title: "E-mail enviado ao cliente", description: `Destinatário: ${r.destinatario}.` }),
    onError: (e) =>
      toast({ title: "Não foi possível notificar o cliente", description: mensagemErro(e), variant: "destructive" }),
    // Sucesso ou falha: o envio fica no histórico
    onSettled: () => qc.invalidateQueries({ queryKey: chaveNotificacoes(ordemId) }),
  });
}
