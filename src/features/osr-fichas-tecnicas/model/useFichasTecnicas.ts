import { useMutation, useQueryClient } from "@tanstack/react-query";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { alterarAtivoFicha, salvarFicha, type SalvarFichaInput } from "../api/salvarFicha";

/** Mensagem amigável para a ficha ativa duplicada (índice único parcial por carcaça). */
export function erroFicha(e: unknown): string {
  const err = e as { code?: string; message?: string } | null;
  if (err?.code === "23505" && err.message?.includes("osr_fichas_origem_ativa_uk")) {
    return "Já existe uma ficha técnica ativa para esta carcaça. Desative-a antes de ativar outra.";
  }
  if (err?.code === "23505" && err.message?.includes("osr_fichas_insumos_produto_uk")) {
    return "O mesmo insumo foi informado mais de uma vez.";
  }
  return mensagemErro(e);
}

export function validarFicha(input: SalvarFichaInput): string | null {
  if (!input.produto_origem_id) return "Selecione a carcaça (produto de origem).";
  if (!input.produto_final_id) return "Selecione o produto final recondicionado.";
  if (input.produto_origem_id === input.produto_final_id) {
    return "O produto final deve ser diferente da carcaça de origem.";
  }
  if (input.tempo_padrao_min != null && !(input.tempo_padrao_min > 0)) {
    return "O tempo padrão deve ser maior que zero.";
  }
  const vistos = new Set<string>();
  for (const i of input.insumos) {
    if (!(i.quantidade_prevista > 0)) return "Informe a quantidade prevista de todos os insumos.";
    if (vistos.has(i.produto_id)) return "O mesmo insumo foi informado mais de uma vez.";
    vistos.add(i.produto_id);
  }
  return null;
}

export function useFichasTecnicas() {
  const queryClient = useQueryClient();
  // ["osr"] cobre a grade de fichas e a prévia de estoque no detalhe da OSR
  const atualizar = () => queryClient.invalidateQueries({ queryKey: ["osr"] });

  const salvar = useMutation({
    mutationFn: async (input: SalvarFichaInput) => {
      const erro = validarFicha(input);
      if (erro) throw new Error(erro);
      return salvarFicha(input);
    },
    onSuccess: (_id, input) => {
      toast({ title: input.id ? "Ficha técnica atualizada" : "Ficha técnica criada" });
      atualizar();
    },
    onError: (e) =>
      toast({ title: "Não foi possível salvar a ficha técnica", description: erroFicha(e), variant: "destructive" }),
  });

  const alterarAtivo = useMutation({
    mutationFn: ({ id, ativo }: { id: string; ativo: boolean }) => alterarAtivoFicha(id, ativo),
    onSuccess: (_r, { ativo }) => {
      toast({ title: ativo ? "Ficha técnica reativada" : "Ficha técnica desativada" });
      atualizar();
    },
    onError: (e) =>
      toast({ title: "Não foi possível alterar a ficha técnica", description: erroFicha(e), variant: "destructive" }),
  });

  return { salvar, alterarAtivo };
}
