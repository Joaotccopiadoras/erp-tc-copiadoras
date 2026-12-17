import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { atualizarItem, atualizarOrdem, itemFinalizado, type OsrItem, type OsrOrdemDetalhe } from "@/entities/osr";
import { finalizarItem, type FinalizarItemParams } from "../api/finalizarItem";

export function useAlterarStatusOsr() {
  const queryClient = useQueryClient();
  const aoConcluir = (titulo: string) => () => {
    toast({ title: titulo });
    queryClient.invalidateQueries({ queryKey: ["osr"] });
  };
  const aoFalhar = (e: unknown) =>
    toast({ title: "Não foi possível atualizar a OSR", description: mensagemErro(e), variant: "destructive" });

  const iniciarOrdem = useMutation({
    mutationFn: async (ordem: OsrOrdemDetalhe) => {
      if (ordem.status !== "Pendente") throw new Error("Somente OSR pendente pode ser iniciada.");
      if (!ordem.tecnico_id) throw new Error("Defina o técnico antes de iniciar a OSR.");
      await atualizarOrdem(ordem.id, { status: "Em Andamento", data_inicio: new Date().toISOString() });
    },
    onSuccess: aoConcluir("OSR iniciada"),
    onError: aoFalhar,
  });

  const concluirOrdem = useMutation({
    mutationFn: async (ordem: OsrOrdemDetalhe) => {
      if (ordem.status !== "Em Andamento") throw new Error("Somente OSR em andamento pode ser concluída.");
      const pendentes = ordem.itens.filter((i) => !itemFinalizado(i.status));
      if (pendentes.length > 0) {
        throw new Error(`Ainda há ${pendentes.length} item(ns) sem conclusão ou descarte.`);
      }
      await atualizarOrdem(ordem.id, { status: "Concluída", data_conclusao: new Date().toISOString() });
    },
    onSuccess: aoConcluir("OSR concluída"),
    onError: aoFalhar,
  });

  const iniciarItem = useMutation({
    mutationFn: async ({ ordem, item }: { ordem: OsrOrdemDetalhe; item: OsrItem }) => {
      if (!ordem.tecnico_id) throw new Error("Defina o técnico antes de iniciar o item.");
      const agora = new Date().toISOString();
      await atualizarItem(item.id, { status: "Em Andamento", data_inicio: agora });
      if (ordem.status === "Pendente") {
        await atualizarOrdem(ordem.id, { status: "Em Andamento", data_inicio: agora });
      }
    },
    onSuccess: aoConcluir("Item em andamento"),
    onError: aoFalhar,
  });

  const finalizar = useMutation({
    mutationFn: async (p: FinalizarItemParams) => {
      if (!Number.isFinite(p.tempoMin) || p.tempoMin <= 0) throw new Error("Informe o tempo gasto em minutos.");
      if (p.resultado === "SUCESSO" && !p.servicoExecutado.trim()) throw new Error("Descreva o serviço executado.");
      if (p.resultado === "FALHA" && p.motivo.trim().length < 5) {
        throw new Error("Informe o motivo do descarte para reciclagem (mínimo de 5 caracteres).");
      }
      if (p.resultado === "SUCESSO" && p.semCondicoes && p.motivo.trim().length < 5) {
        throw new Error("Informe por que a carcaça não suporta novos recondicionamentos.");
      }
      await finalizarItem(p);
      return p.resultado;
    },
    onSuccess: (resultado) => {
      toast({ title: resultado === "SUCESSO" ? "Item concluído" : "Item descartado para reciclagem" });
      queryClient.invalidateQueries({ queryKey: ["osr"] });
    },
    onError: aoFalhar,
  });

  return { iniciarOrdem, concluirOrdem, iniciarItem, finalizar };
}
