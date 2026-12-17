import { useMemo, useState } from "react";
import { Loader2, Plus } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import type { ClienteResumo } from "@/entities/cliente";
import type { OsrOrdemDetalhe } from "@/entities/osr";
import { novoItemRascunho, prefixoSeriePrevia, type ItemRascunho } from "../model/types";
import { useAdicionarItensOsr, validarItens } from "../model/useAbrirOsr";
import { ItensRascunhoEditor } from "./ItensRascunhoEditor";

interface Props {
  ordem: OsrOrdemDetalhe;
  onConcluido: () => void;
  onCancelar: () => void;
}

/** Inclusão de novos itens em uma OSR Pendente / Em Andamento (mesmo formulário da abertura). */
export function AdicionarItensOsr({ ordem, onConcluido, onCancelar }: Props) {
  const [itens, setItens] = useState<ItemRascunho[]>(() => [novoItemRascunho()]);
  const adicionar = useAdicionarItensOsr();

  const clienteCabecalho: ClienteResumo | null = ordem.cliente ? { ...ordem.cliente, cnpj_cpf: null } : null;
  const prefixoPrevia = useMemo(
    () => prefixoSeriePrevia(ordem.tecnico?.sigla_tecnico, ordem.cliente?.codigo_sequencial),
    [ordem.tecnico, ordem.cliente],
  );

  const salvar = () => {
    const erro = validarItens(
      itens,
      ordem.tecnico_id,
      !!ordem.tecnico?.sigla_tecnico,
      ordem.itens.map((i) => i.ativo_id),
    );
    if (erro) {
      toast({ title: "Atenção", description: erro, variant: "destructive" });
      return;
    }
    adicionar.mutate(
      { ordemId: ordem.id, clienteId: ordem.cliente_id, itens },
      {
        onSuccess: (total) => {
          toast({ title: `${total} item(ns) adicionado(s) à OSR` });
          onConcluido();
        },
        onError: (e) => toast({ title: "Erro ao adicionar itens", description: mensagemErro(e), variant: "destructive" }),
      },
    );
  };

  return (
    <div className="bg-white rounded-xl border border-emerald-200 p-3 sm:p-4 space-y-4">
      <ItensRascunhoEditor
        titulo="Novos itens"
        itens={itens}
        setItens={setItens}
        clienteCabecalho={clienteCabecalho}
        prefixoPrevia={prefixoPrevia}
      />
      <div className="flex flex-col-reverse sm:flex-row justify-end gap-2 pt-3 border-t">
        <Button variant="outline" onClick={onCancelar} disabled={adicionar.isPending}>
          Cancelar
        </Button>
        <Button
          onClick={salvar}
          disabled={adicionar.isPending || itens.length === 0}
          className="bg-emerald-600 hover:bg-emerald-700 text-white gap-2"
        >
          {adicionar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Plus className="w-4 h-4" />}
          Adicionar à OSR
        </Button>
      </div>
    </div>
  );
}
