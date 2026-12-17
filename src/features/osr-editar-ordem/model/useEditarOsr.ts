import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  atualizarAtivo,
  atualizarItem,
  atualizarOrdem,
  ordemAberta,
  type OsrItem,
  type OsrOrdem,
  type OsrPrioridade,
  type PrimeiroRecondicionamento,
  type PropriedadeCarcaca,
} from "@/entities/osr";
import { removerItemOsr } from "../api/editarOrdem";

export interface CabecalhoOsrPatch {
  cliente_id: string | null;
  tecnico_id: string | null;
  prioridade: OsrPrioridade;
  observacoes: string | null;
}

export interface ItemPendentePatch {
  defeito_id: string | null;
  defeito_relatado: string | null;
  /** Somente para item que não é reincidência (reincidência é sempre 'NÃO'). */
  primeiro_recondicionamento?: PrimeiroRecondicionamento;
  propriedade_carcaca: PropriedadeCarcaca;
}

export function useEditarOsr() {
  const queryClient = useQueryClient();
  const invalidar = () => queryClient.invalidateQueries({ queryKey: ["osr"] });
  const aoFalhar = (titulo: string) => (e: unknown) =>
    toast({ title: titulo, description: mensagemErro(e), variant: "destructive" });

  const salvarCabecalho = useMutation({
    mutationFn: async ({ ordem, patch }: { ordem: Pick<OsrOrdem, "id" | "status">; patch: CabecalhoOsrPatch }) => {
      if (!ordemAberta(ordem.status)) throw new Error("Somente OSR pendente ou em andamento pode ser editada.");
      if (ordem.status === "Em Andamento" && !patch.tecnico_id) {
        throw new Error("OSR em andamento precisa de um técnico responsável.");
      }
      await atualizarOrdem(ordem.id, {
        ...patch,
        observacoes: patch.observacoes?.trim() ? patch.observacoes.trim() : null,
      });
    },
    onSuccess: () => {
      toast({ title: "OSR atualizada" });
      invalidar();
    },
    onError: aoFalhar("Não foi possível salvar a OSR"),
  });

  const salvarItem = useMutation({
    mutationFn: async ({ item, patch }: { item: OsrItem; patch: ItemPendentePatch }) => {
      if (item.status !== "Pendente") throw new Error("Somente itens pendentes podem ser editados.");
      const { propriedade_carcaca, ...camposItem } = patch;
      await atualizarItem(item.id, {
        ...camposItem,
        defeito_relatado: camposItem.defeito_relatado?.trim() ? camposItem.defeito_relatado.trim() : null,
      });
      if (item.ativo && item.ativo.propriedade_carcaca !== propriedade_carcaca) {
        await atualizarAtivo(item.ativo_id, { propriedade_carcaca });
      }
    },
    onSuccess: () => {
      toast({ title: "Item atualizado" });
      invalidar();
    },
    onError: aoFalhar("Não foi possível salvar o item"),
  });

  const removerItem = useMutation({
    mutationFn: (item: OsrItem) => removerItemOsr(item.id),
    onSuccess: () => {
      toast({ title: "Item removido da OSR", description: "O ativo voltou a ficar disponível." });
      invalidar();
    },
    onError: aoFalhar("Não foi possível remover o item"),
  });

  return { salvarCabecalho, salvarItem, removerItem };
}
