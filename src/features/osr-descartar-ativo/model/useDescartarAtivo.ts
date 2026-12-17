import { useMutation, useQueryClient } from "@tanstack/react-query";
import { db } from "@/shared/lib/supabase/db";
import { atualizarAtivo, atualizarItem } from "@/entities/osr";

interface Params {
  ativoId: string;
  motivo: string;
  /** Item da OSR em que o descarte foi decidido (opcional). */
  itemId?: string;
}

export function useDescartarAtivo(onSucesso?: () => void) {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async ({ ativoId, motivo, itemId }: Params) => {
      if (motivo.trim().length < 5) throw new Error("Descreva o motivo do descarte (mínimo de 5 caracteres).");
      const { data } = await db.auth.getUser();
      const agora = new Date().toISOString();
      await atualizarAtivo(ativoId, {
        status: "Descartado",
        data_descarte: agora,
        motivo_descarte: motivo.trim(),
        descartado_por: data.user?.email ?? null,
      });
      if (itemId) await atualizarItem(itemId, { status: "Descartado", data_conclusao: agora });
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["osr"] });
      onSucesso?.();
    },
  });
}
