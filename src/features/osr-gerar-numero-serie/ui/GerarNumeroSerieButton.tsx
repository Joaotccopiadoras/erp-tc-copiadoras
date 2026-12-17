import { Loader2, QrCode } from "lucide-react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/shared/components/ui/button";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import type { OsrTecnicoRef } from "@/entities/osr";
import { atribuirNumeroSerie } from "../api/atribuirNumeroSerie";

interface Props {
  ativoId: string;
  tecnico: OsrTecnicoRef | null;
  onGerado?: (numero: string) => void;
}

export function GerarNumeroSerieButton({ ativoId, tecnico, onGerado }: Props) {
  const queryClient = useQueryClient();
  const mutation = useMutation({
    mutationFn: () => atribuirNumeroSerie(ativoId, tecnico!.id),
    onSuccess: (numero) => {
      toast({ title: "Nº de série gerado", description: numero });
      queryClient.invalidateQueries({ queryKey: ["osr"] });
      onGerado?.(numero);
    },
    onError: (e) => toast({ title: "Erro ao gerar nº de série", description: mensagemErro(e), variant: "destructive" }),
  });

  const motivoBloqueio = !tecnico
    ? "Defina o técnico da OSR para gerar o nº de série."
    : !tecnico.sigla_tecnico
      ? "Técnico sem sigla. Cadastre em Configurações > Quadro Operacional (RH)."
      : null;

  return (
    <Button
      size="sm"
      variant="outline"
      onClick={() => mutation.mutate()}
      disabled={!!motivoBloqueio || mutation.isPending}
      title={motivoBloqueio ?? "Gerar nº de série TC (16 caracteres)"}
      className="h-7 text-[11px] gap-1 border-indigo-200 text-indigo-700 hover:bg-indigo-50"
    >
      {mutation.isPending ? <Loader2 className="w-3 h-3 animate-spin" /> : <QrCode className="w-3 h-3" />}
      Gerar nº de série
    </Button>
  );
}
