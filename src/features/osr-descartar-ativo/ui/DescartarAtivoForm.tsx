import { useState } from "react";
import { Trash2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Textarea } from "@/shared/components/ui/textarea";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { useDescartarAtivo } from "../model/useDescartarAtivo";

interface Props {
  ativoId: string;
  itemId?: string;
  /** Rótulo do botão que abre o formulário. */
  rotulo?: string;
}

/** Descarte definitivo: o ativo não poderá entrar em novas OSR. */
export function DescartarAtivoForm({ ativoId, itemId, rotulo = "Descartar para reciclagem" }: Props) {
  const [aberto, setAberto] = useState(false);
  const [motivo, setMotivo] = useState("");
  const mutation = useDescartarAtivo(() => {
    toast({ title: "Ativo descartado para reciclagem", description: "Ele não poderá entrar em novas OSR." });
    setAberto(false);
    setMotivo("");
  });

  if (!aberto) {
    return (
      <Button
        size="sm"
        variant="outline"
        onClick={() => setAberto(true)}
        className="h-7 text-[11px] gap-1 text-red-600 border-red-200 hover:bg-red-50"
      >
        <Trash2 className="w-3 h-3" /> {rotulo}
      </Button>
    );
  }

  return (
    <div className="w-full space-y-2 bg-red-50/60 border border-red-200 rounded-lg p-3">
      <label className="text-[11px] font-bold uppercase text-red-700">Motivo do descarte para reciclagem *</label>
      <Textarea
        value={motivo}
        onChange={(e) => setMotivo(e.target.value)}
        placeholder="Ex.: carcaça trincada, sem viabilidade de recondicionamento..."
        className="bg-white min-h-[60px] text-sm"
      />
      <div className="flex justify-end gap-2">
        <Button size="sm" variant="outline" onClick={() => setAberto(false)} disabled={mutation.isPending}>
          Cancelar
        </Button>
        <Button
          size="sm"
          onClick={() =>
            mutation.mutate(
              { ativoId, itemId, motivo },
              { onError: (e) => toast({ title: "Erro ao descartar", description: mensagemErro(e), variant: "destructive" }) },
            )
          }
          disabled={mutation.isPending}
          className="bg-red-600 hover:bg-red-700 text-white"
        >
          Confirmar descarte
        </Button>
      </div>
    </div>
  );
}
