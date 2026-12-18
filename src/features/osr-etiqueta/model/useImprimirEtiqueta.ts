import { useState } from "react";
import { flushSync } from "react-dom";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { registrarImpressaoEtiqueta } from "../api/registrarImpressao";

/**
 * Monta a etiqueta na página, abre a impressão do navegador e registra a
 * impressão no banco. A etiqueta sai da página quando a impressão termina.
 */
export function useImprimirEtiqueta(ativoId: string) {
  const qc = useQueryClient();
  const [montada, setMontada] = useState(false);

  const registrar = useMutation({
    mutationFn: () => registrarImpressaoEtiqueta(ativoId),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["osr"] }),
    onError: (e) =>
      toast({ title: "Impressão não registrada", description: mensagemErro(e), variant: "destructive" }),
  });

  const imprimir = () => {
    flushSync(() => setMontada(true));
    window.addEventListener("afterprint", () => setMontada(false), { once: true });
    window.print();
    registrar.mutate();
  };

  return { montada, imprimir, registrando: registrar.isPending };
}
