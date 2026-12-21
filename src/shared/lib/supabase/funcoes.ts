import { FunctionsHttpError } from "@supabase/supabase-js";
import { supabase } from "./client";

/** Erro devolvido por uma Edge Function ({ erro, codigo }), com o código para a tela reagir. */
export class ErroFuncao extends Error {
  readonly codigo: string;
  readonly status: number;
  constructor(mensagem: string, codigo: string, status: number) {
    super(mensagem);
    this.name = "ErroFuncao";
    this.codigo = codigo;
    this.status = status;
  }
}

/**
 * Chama uma Edge Function com o JWT da sessão (supabase.functions.invoke) e
 * converte a resposta de erro ({ erro, codigo }) em ErroFuncao legível.
 */
export async function invocarFuncao<T>(nome: string, corpo: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.functions.invoke(nome, { body: corpo });
  if (!error) return data as T;

  if (error instanceof FunctionsHttpError) {
    const resposta = error.context as Response;
    const detalhe = (await resposta.json().catch(() => null)) as { erro?: string; codigo?: string } | null;
    throw new ErroFuncao(
      detalhe?.erro || `O servidor recusou o pedido (HTTP ${resposta.status}).`,
      detalhe?.codigo || "ERRO",
      resposta.status,
    );
  }
  throw new ErroFuncao(
    "Não foi possível falar com o servidor de integrações. Verifique a conexão e se a função foi publicada.",
    "REDE",
    0,
  );
}
