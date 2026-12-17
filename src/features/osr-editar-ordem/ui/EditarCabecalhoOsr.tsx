import { useState } from "react";
import { Building2, HardHat, Loader2, Save, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Textarea } from "@/shared/components/ui/textarea";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { toast } from "@/shared/hooks/use-toast";
import { ClienteSearchModal, formatarCodigoCliente, nomeCliente } from "@/entities/cliente";
import { TecnicoSearchModal } from "@/entities/tecnico";
import { OSR_PRIORIDADES, type OsrClienteRef, type OsrOrdemDetalhe, type OsrPrioridade, type OsrTecnicoRef } from "@/entities/osr";
import { useEditarOsr } from "../model/useEditarOsr";

interface Props {
  ordem: OsrOrdemDetalhe;
  onFechar: () => void;
}

const LABEL = "text-xs font-bold text-slate-500 uppercase";

/** Edição do cabeçalho (cliente, técnico, prioridade, observações) de OSR Pendente / Em Andamento. */
export function EditarCabecalhoOsr({ ordem, onFechar }: Props) {
  const [cliente, setCliente] = useState<OsrClienteRef | null>(ordem.cliente);
  const [tecnico, setTecnico] = useState<OsrTecnicoRef | null>(ordem.tecnico);
  const [prioridade, setPrioridade] = useState<OsrPrioridade>(ordem.prioridade);
  const [observacoes, setObservacoes] = useState(ordem.observacoes ?? "");
  const [modal, setModal] = useState<"cliente" | "tecnico" | null>(null);
  const { salvarCabecalho } = useEditarOsr();

  const salvar = () =>
    salvarCabecalho.mutate(
      {
        ordem,
        patch: {
          cliente_id: cliente?.id ?? null,
          tecnico_id: tecnico?.id ?? null,
          prioridade,
          observacoes,
        },
      },
      { onSuccess: onFechar },
    );

  return (
    <div className="bg-white rounded-xl border border-indigo-200 p-3 sm:p-4 space-y-4">
      <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
        <div className="space-y-1 md:col-span-2">
          <label className={LABEL}>Cliente de origem</label>
          <div className="flex gap-2">
            <Button
              variant="outline"
              onClick={() => setModal("cliente")}
              className="flex-1 justify-start gap-2 font-normal bg-white overflow-hidden"
            >
              <Building2 className="w-4 h-4 text-slate-400 shrink-0" />
              {cliente ? (
                <span className="truncate">
                  <span className="font-mono font-bold mr-2">{formatarCodigoCliente(cliente.codigo_sequencial)}</span>
                  {nomeCliente(cliente)}
                </span>
              ) : (
                <span className="text-slate-400 truncate">Estoque próprio (0000)</span>
              )}
            </Button>
            {cliente && (
              <Button variant="ghost" size="icon" onClick={() => setCliente(null)} title="Limpar cliente">
                <X className="w-4 h-4" />
              </Button>
            )}
          </div>
          <p className="text-[11px] text-slate-500">
            Não altera o cliente de origem nem o nº de série dos itens já cadastrados.
          </p>
        </div>

        <div className="space-y-1">
          <label className={LABEL}>Técnico responsável</label>
          <Button
            variant="outline"
            onClick={() => setModal("tecnico")}
            className="w-full justify-start gap-2 font-normal bg-white overflow-hidden"
          >
            <HardHat className="w-4 h-4 text-slate-400 shrink-0" />
            {tecnico ? (
              <span className="truncate">
                <span className="font-mono font-bold mr-2">{tecnico.sigla_tecnico ?? "??"}</span>
                {tecnico.nome}
              </span>
            ) : (
              <span className="text-slate-400">Selecionar técnico</span>
            )}
          </Button>
        </div>

        <div className="space-y-1">
          <label className={LABEL}>Prioridade</label>
          <Select value={prioridade} onValueChange={(v) => setPrioridade(v as OsrPrioridade)}>
            <SelectTrigger className="bg-white">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {OSR_PRIORIDADES.map((p) => (
                <SelectItem key={p} value={p}>
                  {p}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>

        <div className="space-y-1 md:col-span-2">
          <label className={LABEL}>Observações</label>
          <Textarea
            value={observacoes}
            onChange={(e) => setObservacoes(e.target.value)}
            className="bg-white min-h-[56px]"
            placeholder="Informações gerais da OSR..."
          />
        </div>
      </div>

      <div className="flex flex-col-reverse sm:flex-row justify-end gap-2 pt-3 border-t">
        <Button variant="outline" onClick={onFechar} disabled={salvarCabecalho.isPending}>
          Cancelar
        </Button>
        <Button
          onClick={salvar}
          disabled={salvarCabecalho.isPending}
          className="bg-indigo-600 hover:bg-indigo-700 text-white gap-2"
        >
          {salvarCabecalho.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
          Salvar alterações
        </Button>
      </div>

      <ClienteSearchModal
        isOpen={modal === "cliente"}
        onClose={() => setModal(null)}
        onSelect={(c) => setCliente(c)}
      />
      <TecnicoSearchModal
        isOpen={modal === "tecnico"}
        onClose={() => setModal(null)}
        onSelect={(t) => {
          setTecnico(t);
          if (!t.sigla_tecnico) {
            toast({
              title: "Técnico sem sigla",
              description: "Sem sigla não é possível gerar nº de série. Cadastre em Configurações > Quadro Operacional (RH).",
            });
          }
        }}
      />
    </div>
  );
}
