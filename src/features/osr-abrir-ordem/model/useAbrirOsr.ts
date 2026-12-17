import { useMutation, useQueryClient } from "@tanstack/react-query";
import { abrirOsr } from "../api/abrirOsr";
import type { AbrirOsrInput } from "./types";

/** Validação no cliente (o servidor valida de novo). Retorna a mensagem de erro ou null. */
export function validarAbertura(input: AbrirOsrInput, tecnicoTemSigla: boolean): string | null {
  if (input.itens.length === 0) return "Inclua ao menos um item na OSR.";
  const ativosRepetidos = input.itens
    .map((i) => i.ativoExistente?.id)
    .filter((id, idx, arr) => id && arr.indexOf(id) !== idx);
  if (ativosRepetidos.length > 0) return "O mesmo ativo foi incluído mais de uma vez.";
  for (const [idx, item] of input.itens.entries()) {
    if (!item.ativoExistente && !item.produto && !item.descricao.trim()) {
      return `Item ${idx + 1}: selecione o produto do catálogo ou descreva o suprimento/peça.`;
    }
    if (item.ativoExistente?.sem_condicoes_novo_recond || item.ativoExistente?.status === "Descartado") {
      return `Item ${idx + 1}: esta carcaça não pode entrar em nova OSR (sem condições ou descartada para reciclagem).`;
    }
  }
  const precisaSerie = input.itens.some((i) => i.gerarNumeroSerie && !i.ativoExistente?.numero_serie);
  if (precisaSerie && !input.tecnicoId) return "Selecione o técnico para gerar o nº de série.";
  if (precisaSerie && !tecnicoTemSigla) {
    return "O técnico selecionado não tem sigla. Cadastre em Configurações > Quadro Operacional (RH) ou desmarque a geração do nº de série.";
  }
  return null;
}

export function useAbrirOsr() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: abrirOsr,
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ["osr"] }),
  });
}
