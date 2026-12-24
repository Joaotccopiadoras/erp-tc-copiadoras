import { useState } from "react";
import { Barcode, Trash2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";

interface Props {
  aberto: boolean;
  produto: string;
  quantidade: number;
  series: string[];
  onFechar: () => void;
  onSalvar: (series: string[]) => void;
}

/** Números de série do item: leitor de código de barras (Enter) ou colar uma lista. */
export function SeriesDialog(props: Props) {
  return props.aberto ? <Conteudo {...props} /> : null;
}

function Conteudo({ produto, quantidade, series, onFechar, onSalvar }: Props) {
  const [lista, setLista] = useState<string[]>(series);
  const [leitura, setLeitura] = useState("");
  const [colar, setColar] = useState("");
  const [aviso, setAviso] = useState<string | null>(null);

  const incluir = (novos: string[]) => {
    const limpos = novos.map((s) => s.trim()).filter(Boolean);
    const repetidos = limpos.filter((s) => lista.includes(s));
    const unicos = [...new Set(limpos.filter((s) => !lista.includes(s)))];
    const cabem = unicos.slice(0, Math.max(quantidade - lista.length, 0));
    setLista((l) => [...l, ...cabem]);
    setAviso(
      repetidos.length
        ? `Já informada(s): ${repetidos.join(", ")}`
        : cabem.length < unicos.length
          ? `Limite de ${quantidade} série(s) atingido.`
          : null,
    );
  };

  const completo = lista.length === quantidade;

  return (
    <Dialog open onOpenChange={(v) => !v && onFechar()}>
      <DialogContent className="grid-cols-[minmax(0,1fr)] w-[calc(100vw-2rem)] sm:max-w-lg max-h-[90vh] overflow-y-auto overflow-x-hidden">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2 min-w-0">
            <Barcode className="w-5 h-5 text-indigo-600 shrink-0" /> <span className="truncate">Séries: {produto}</span>
          </DialogTitle>
          <DialogDescription>
            Informe {quantidade} número(s) de série. {lista.length}/{quantidade} lido(s).
          </DialogDescription>
        </DialogHeader>

        <div className="space-y-3 min-w-0">
          <Input
            autoFocus
            value={leitura}
            onChange={(e) => setLeitura(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter") {
                e.preventDefault();
                incluir([leitura]);
                setLeitura("");
              }
            }}
            placeholder="Bipe ou digite a série e tecle Enter"
            disabled={completo}
            className="bg-white font-mono"
          />
          <div className="space-y-1">
            <Textarea
              value={colar}
              onChange={(e) => setColar(e.target.value)}
              placeholder="Ou cole várias séries (uma por linha)"
              className="bg-white min-h-[70px] font-mono text-xs"
              disabled={completo}
            />
            <Button
              type="button"
              variant="outline"
              size="sm"
              disabled={!colar.trim() || completo}
              onClick={() => {
                incluir(colar.split(/[\n;,]+/));
                setColar("");
              }}
            >
              Incluir lista
            </Button>
          </div>
          {aviso && <p className="text-xs text-amber-700">{aviso}</p>}
          <div className="max-h-48 overflow-y-auto border border-slate-200 rounded-lg divide-y divide-slate-100">
            {lista.length === 0 ? (
              <p className="p-3 text-xs text-slate-400 italic">Nenhuma série informada.</p>
            ) : (
              lista.map((s, i) => (
                <div key={s} className="flex items-center justify-between px-3 py-1.5 text-sm">
                  <span className="font-mono truncate">
                    <span className="text-slate-400 mr-2">{i + 1}.</span>
                    {s}
                  </span>
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon"
                    className="h-7 w-7 text-red-500"
                    onClick={() => setLista((l) => l.filter((x) => x !== s))}
                    aria-label={`Remover série ${s}`}
                  >
                    <Trash2 className="w-3.5 h-3.5" />
                  </Button>
                </div>
              ))
            )}
          </div>
        </div>

        <DialogFooter>
          <Button variant="outline" onClick={onFechar}>
            Cancelar
          </Button>
          <Button
            onClick={() => {
              onSalvar(lista);
              onFechar();
            }}
          >
            {completo ? "Confirmar séries" : `Salvar ${lista.length} de ${quantidade}`}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
