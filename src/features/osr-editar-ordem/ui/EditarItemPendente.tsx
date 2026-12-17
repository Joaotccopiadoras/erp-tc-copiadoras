import { useState } from "react";
import { Bug, Loader2, Save, Trash2, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import {
  AlertDialog,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/shared/components/ui/alert-dialog";
import {
  DefeitoSearchModal,
  OPCOES_PRIMEIRO_RECOND,
  PROPRIEDADES_CARCACA,
  PROPRIEDADE_CARCACA_LABEL,
  descricaoAtivo,
  type OsrItem,
  type PrimeiroRecondicionamento,
  type PropriedadeCarcaca,
} from "@/entities/osr";
import { useEditarOsr } from "../model/useEditarOsr";

interface Props {
  item: OsrItem;
  /** Ativo com histórico anterior: 1º recondicionamento fica travado em 'NÃO'. */
  reincidente: boolean;
  onFechar: () => void;
}

type Defeito = NonNullable<OsrItem["defeito"]>;

const LABEL = "text-[11px] font-bold text-slate-500 uppercase";

/** Edição inline de item Pendente: defeito, defeito relatado, 1º recondicionamento e propriedade da carcaça. */
export function EditarItemPendente({ item, reincidente, onFechar }: Props) {
  const [defeito, setDefeito] = useState<Defeito | null>(item.defeito ?? null);
  const [relatado, setRelatado] = useState(item.defeito_relatado ?? "");
  const [primeiro, setPrimeiro] = useState<PrimeiroRecondicionamento>(item.primeiro_recondicionamento ?? "INDEFINIDO");
  const [propriedade, setPropriedade] = useState<PropriedadeCarcaca>(item.ativo?.propriedade_carcaca ?? "EMPRESA");
  const [modalDefeito, setModalDefeito] = useState(false);
  const { salvarItem } = useEditarOsr();

  const salvar = () =>
    salvarItem.mutate(
      {
        item,
        patch: {
          defeito_id: defeito?.id ?? null,
          defeito_relatado: relatado,
          propriedade_carcaca: propriedade,
          ...(reincidente ? {} : { primeiro_recondicionamento: primeiro }),
        },
      },
      { onSuccess: onFechar },
    );

  return (
    <div className="w-full space-y-3 border border-indigo-200 bg-indigo-50/40 rounded-lg p-3">
      <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
        <div className="space-y-1">
          <label className={LABEL}>Defeito (catálogo)</label>
          <div className="flex gap-2">
            <Button
              variant="outline"
              onClick={() => setModalDefeito(true)}
              className="flex-1 justify-start gap-2 bg-white font-normal overflow-hidden"
            >
              <Bug className="w-4 h-4 text-purple-500 shrink-0" />
              <span className={`truncate ${defeito ? "" : "text-slate-400"}`}>{defeito?.descricao ?? "Selecionar defeito"}</span>
            </Button>
            {defeito && (
              <Button variant="ghost" size="icon" onClick={() => setDefeito(null)}>
                <X className="w-4 h-4" />
              </Button>
            )}
          </div>
        </div>
        <div className="space-y-1">
          <label className={LABEL}>Defeito relatado</label>
          <Input value={relatado} onChange={(e) => setRelatado(e.target.value)} className="bg-white" />
        </div>
        <div className="space-y-1">
          <label className={LABEL}>Primeiro recondicionamento?</label>
          <div className={`flex bg-white border rounded-md p-0.5 ${reincidente ? "opacity-60" : ""}`}>
            {OPCOES_PRIMEIRO_RECOND.map((op) => (
              <button
                key={op}
                type="button"
                disabled={reincidente}
                onClick={() => setPrimeiro(op)}
                title={reincidente ? "Ativo reincidente: sempre NÃO" : undefined}
                className={`flex-1 text-xs font-bold py-1.5 rounded ${
                  (reincidente ? "NÃO" : primeiro) === op ? "bg-emerald-600 text-white" : "text-slate-500"
                }`}
              >
                {op}
              </button>
            ))}
          </div>
        </div>
        <div className="space-y-1">
          <label className={LABEL}>Propriedade da carcaça</label>
          <div className="flex bg-white border rounded-md p-0.5">
            {PROPRIEDADES_CARCACA.map((p) => (
              <button
                key={p}
                type="button"
                onClick={() => setPropriedade(p)}
                className={`flex-1 text-xs font-bold py-1.5 rounded ${
                  propriedade === p ? "bg-slate-700 text-white" : "text-slate-500"
                }`}
              >
                {PROPRIEDADE_CARCACA_LABEL[p]}
              </button>
            ))}
          </div>
        </div>
      </div>

      <div className="flex flex-col-reverse sm:flex-row justify-end gap-2">
        <Button size="sm" variant="outline" onClick={onFechar} disabled={salvarItem.isPending}>
          Cancelar
        </Button>
        <Button
          size="sm"
          onClick={salvar}
          disabled={salvarItem.isPending}
          className="bg-indigo-600 hover:bg-indigo-700 text-white gap-1"
        >
          {salvarItem.isPending ? <Loader2 className="w-3 h-3 animate-spin" /> : <Save className="w-3 h-3" />}
          Salvar item
        </Button>
      </div>

      <DefeitoSearchModal
        isOpen={modalDefeito}
        onClose={() => setModalDefeito(false)}
        onSelect={(d) => setDefeito({ id: d.id, codigo: d.codigo, descricao: d.descricao })}
      />
    </div>
  );
}

/** Remove item Pendente da OSR (com confirmação). */
export function RemoverItemButton({ item }: { item: OsrItem }) {
  const [aberto, setAberto] = useState(false);
  const { removerItem } = useEditarOsr();

  return (
    <>
      <Button
        size="sm"
        variant="ghost"
        onClick={() => setAberto(true)}
        className="h-7 text-[11px] gap-1 text-red-600 hover:bg-red-50"
      >
        <Trash2 className="w-3 h-3" /> Remover
      </Button>
      <AlertDialog open={aberto} onOpenChange={(v) => !removerItem.isPending && setAberto(v)}>
        <AlertDialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-lg">
          <AlertDialogHeader>
            <AlertDialogTitle>Remover item da OSR?</AlertDialogTitle>
            <AlertDialogDescription>
              {descricaoAtivo(item.ativo)} sairá desta OSR. O ativo (e o nº de série, se já gerado) continua cadastrado e
              volta a ficar disponível.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={removerItem.isPending}>Voltar</AlertDialogCancel>
            <Button
              onClick={() => removerItem.mutate(item, { onSuccess: () => setAberto(false) })}
              disabled={removerItem.isPending}
              className="bg-red-600 hover:bg-red-700 text-white gap-2"
            >
              {removerItem.isPending && <Loader2 className="w-4 h-4 animate-spin" />}
              Remover item
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </>
  );
}
