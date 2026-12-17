import { useMutation, useQueryClient } from "@tanstack/react-query";
import { abrirOsr } from "../api/abrirOsr";
import { adicionarItensOsr } from "../api/adicionarItens";
import type { AbrirOsrInput, ItemRascunho } from "./types";

/**
 * Validação dos itens no cliente (o servidor valida de novo). Retorna a mensagem de erro ou null.
 * `idsAtivosNaOrdem`: ativos que já estão na OSR (edição), para barrar duplicidade.
 */
export function validarItens(
  itens: ItemRascunho[],
  tecnicoId: string | null,
  tecnicoTemSigla: boolean,
  idsAtivosNaOrdem: string[] = [],
): string | null {
  if (itens.length === 0) return "Inclua ao menos um item na OSR.";
  const ids = [...idsAtivosNaOrdem, ...itens.map((i) => i.ativoExistente?.id).filter((id): id is string => !!id)];
  if (new Set(ids).size !== ids.length) return "O mesmo ativo foi incluído mais de uma vez nesta OSR.";
  for (const [idx, item] of itens.entries()) {
    if (!item.ativoExistente && !item.produto && !item.descricao.trim()) {
      return `Item ${idx + 1}: selecione o produto do catálogo ou descreva o suprimento/peça.`;
    }
    if (item.ativoExistente?.sem_condicoes_novo_recond || item.ativoExistente?.status === "Descartado") {
      return `Item ${idx + 1}: esta carcaça não pode entrar em nova OSR (sem condições ou descartada para reciclagem).`;
    }
  }
  const precisaSerie = itens.some((i) => i.gerarNumeroSerie && !i.ativoExistente?.numero_serie);
  if (precisaSerie && !tecnicoId) return "Selecione o técnico para gerar o nº de série.";
  if (precisaSerie && !tecnicoTemSigla) {
    return "O técnico selecionado não tem sigla. Cadastre em Configurações > Quadro Operacional (RH) ou desmarque a geração do nº de série.";
  }
  return null;
}

/** Validação da abertura completa. */
export function validarAbertura(input: AbrirOsrInput, tecnicoTemSigla: boolean): string | null {
  return validarItens(input.itens, input.tecnicoId, tecnicoTemSigla);
}

export function useAbrirOsr() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: abrirOsr,
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ["osr"] }),
  });
}

export function useAdicionarItensOsr() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: adicionarItensOsr,
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ["osr"] }),
  });
}
