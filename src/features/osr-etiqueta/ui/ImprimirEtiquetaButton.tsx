import { Printer } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { formatarDataHora } from "@/shared/lib/format";
import { descricaoAtivo, type OsrAtivo } from "@/entities/osr";
import { useImprimirEtiqueta } from "../model/useImprimirEtiqueta";
import { EtiquetaTermica } from "./EtiquetaTermica";

interface Props {
  ativo: Pick<OsrAtivo, "id" | "numero_serie" | "descricao" | "produto" | "etiqueta_impressoes" | "etiqueta_impressa_em">;
  /** Mostra "Impressa N vez(es)" ao lado do botão. */
  mostrarContador?: boolean;
  tamanho?: "sm" | "default";
}

/** Imprime a etiqueta térmica (50x30 mm) do ativo. Só aparece para ativo com nº de série. */
export function ImprimirEtiquetaButton({ ativo, mostrarContador = false, tamanho = "sm" }: Props) {
  const { montada, imprimir, registrando } = useImprimirEtiqueta(ativo.id);
  if (!ativo.numero_serie?.trim()) return null;

  const vezes = ativo.etiqueta_impressoes ?? 0;
  return (
    <span className="inline-flex items-center gap-2 flex-wrap">
      <Button
        type="button"
        size={tamanho}
        variant="outline"
        onClick={imprimir}
        disabled={registrando}
        className={tamanho === "sm" ? "h-7 text-[11px] gap-1" : "gap-2"}
        title="Etiqueta térmica 50x30 mm com QR Code da ficha do ativo"
      >
        <Printer className={tamanho === "sm" ? "w-3 h-3" : "w-4 h-4"} /> Imprimir etiqueta
      </Button>
      {mostrarContador && (
        <span className="text-[11px] text-slate-500">
          {vezes > 0
            ? `Impressa ${vezes} ${vezes === 1 ? "vez" : "vezes"}${ativo.etiqueta_impressa_em ? ` · última em ${formatarDataHora(ativo.etiqueta_impressa_em)}` : ""}`
            : "Etiqueta ainda não impressa"}
        </span>
      )}
      {montada && <EtiquetaTermica numeroSerie={ativo.numero_serie} descricao={descricaoAtivo(ativo)} />}
    </span>
  );
}
