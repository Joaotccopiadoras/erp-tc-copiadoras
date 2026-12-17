import { Building2, Home, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { formatarCodigoCliente, nomeCliente, type ClienteResumo } from "@/entities/cliente";
import type { ClienteOrigemItem } from "../model/types";

interface Props {
  valor: ClienteOrigemItem;
  clienteCabecalho: ClienteResumo | null;
  onBuscar: () => void;
  onChange: (valor: ClienteOrigemItem) => void;
}

/** Cliente de origem por item: herda o cabeçalho, interno/TC (0000) ou cliente via modal pesquisável. */
export function ClienteOrigemItemCampo({ valor, clienteCabecalho, onBuscar, onChange }: Props) {
  const rotulo =
    valor.modo === "cliente"
      ? `${formatarCodigoCliente(valor.cliente.codigo_sequencial)} · ${nomeCliente(valor.cliente)}`
      : valor.modo === "interno" || !clienteCabecalho
        ? "Interno / TC (0000)"
        : `${formatarCodigoCliente(clienteCabecalho.codigo_sequencial)} · ${nomeCliente(clienteCabecalho)}`;

  const sufixo = valor.modo === "herdar" ? " (do cabeçalho)" : "";

  return (
    <div className="flex gap-2">
      <Button
        type="button"
        variant="outline"
        onClick={onBuscar}
        className="flex-1 justify-start gap-2 bg-white font-normal overflow-hidden"
        title="Buscar cliente de origem deste item"
      >
        <Building2 className="w-4 h-4 text-blue-500 shrink-0" />
        <span className="truncate">
          <span className="font-mono font-bold">{rotulo}</span>
          <span className="text-slate-400">{sufixo}</span>
        </span>
      </Button>
      {valor.modo !== "interno" && (
        <Button
          type="button"
          variant="outline"
          size="icon"
          onClick={() => onChange({ modo: "interno" })}
          title="Interno / TC (0000)"
        >
          <Home className="w-4 h-4" />
        </Button>
      )}
      {valor.modo !== "herdar" && (
        <Button
          type="button"
          variant="ghost"
          size="icon"
          onClick={() => onChange({ modo: "herdar" })}
          title="Voltar a herdar o cliente do cabeçalho"
        >
          <X className="w-4 h-4" />
        </Button>
      )}
    </div>
  );
}
