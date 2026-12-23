import { useEffect, useMemo, useRef, useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import type { ImagemWebp } from "@/shared/lib/imagem";
import { carregarFichaProduto, removerImagemProduto, salvarImagemProduto, salvarProduto, type ProdutoFicha } from "@/entities/produto";
import { FORMULARIO_VAZIO, formularioDaFicha, montarPayload, validarFormulario, type FormularioProduto } from "./formulario";

export interface ResultadoSalvar {
  id: string;
  criado: boolean;
  /** Produto salvo, mas a imagem falhou (mensagem para o usuário). */
  avisoImagem: string | null;
}

/**
 * Estado da ficha (cadastro/edição), validação, imagem pendente e gravação:
 * primeiro o produto com satélites (fn_log_produto_salvar, uma transação),
 * depois a imagem no bucket, que precisa do id e do tenant do produto.
 * Quem usa remonta o componente (key) quando a ficha recarrega.
 */
export function useProdutoFormulario(ficha: ProdutoFicha | null) {
  const qc = useQueryClient();
  const inicial = useMemo(() => (ficha ? formularioDaFicha(ficha) : FORMULARIO_VAZIO), [ficha]);
  const [form, setForm] = useState<FormularioProduto>(inicial);
  const [imagemNova, setImagemNovaState] = useState<ImagemWebp | null>(null);
  const [removerImagem, setRemoverImagem] = useState(false);
  const previewRef = useRef<string | null>(null);

  // Libera a URL blob: do preview ao trocar a imagem ou desmontar.
  const setImagemNova = (img: ImagemWebp | null) => {
    if (previewRef.current) URL.revokeObjectURL(previewRef.current);
    previewRef.current = img?.previewUrl ?? null;
    setImagemNovaState(img);
    if (img) setRemoverImagem(false);
  };
  useEffect(
    () => () => {
      if (previewRef.current) URL.revokeObjectURL(previewRef.current);
    },
    [],
  );

  const erros = useMemo(() => validarFormulario(form), [form]);
  const alterado = useMemo(
    () => JSON.stringify(form) !== JSON.stringify(inicial) || imagemNova !== null || removerImagem,
    [form, inicial, imagemNova, removerImagem],
  );

  const set = <K extends keyof FormularioProduto>(campo: K, valor: FormularioProduto[K]) =>
    setForm((f) => ({ ...f, [campo]: valor }));
  /** Atualização a partir do estado mais recente (várias mudanças seguidas). */
  const atualizar = (fn: (f: FormularioProduto) => FormularioProduto) => setForm(fn);
  const setFiscal = (parcial: Partial<FormularioProduto["fiscal"]>) => setForm((f) => ({ ...f, fiscal: { ...f.fiscal, ...parcial } }));
  const setMaquina = (parcial: Partial<FormularioProduto["maquina"]>) =>
    setForm((f) => ({ ...f, maquina: { ...f.maquina, ...parcial } }));

  const salvar = useMutation({
    mutationFn: async (): Promise<ResultadoSalvar> => {
      if (erros.length > 0) throw new Error(erros[0].mensagem);
      const r = await salvarProduto(montarPayload(form, ficha?.id ?? null, !!ficha?.maquina));
      let avisoImagem: string | null = null;
      if (imagemNova || (removerImagem && ficha?.imagem_path)) {
        try {
          const ref = ficha ?? (await carregarFichaProduto(r.id));
          const midia = { id: r.id, tenant_id: ref.tenant_id, imagem_path: ref.imagem_path, imagem_thumb_path: ref.imagem_thumb_path };
          if (imagemNova) await salvarImagemProduto(midia, imagemNova);
          else await removerImagemProduto(midia);
        } catch (e) {
          avisoImagem = (e as Error)?.message || "falha no envio";
        }
      }
      return { ...r, avisoImagem };
    },
    onSuccess: (r) => {
      if (!r.avisoImagem) setImagemNova(null);
      qc.invalidateQueries({ queryKey: ["produtos"] });
    },
  });

  return {
    form,
    set,
    atualizar,
    setFiscal,
    setMaquina,
    erros,
    alterado,
    imagemNova,
    setImagemNova,
    removerImagem,
    setRemoverImagem,
    salvar,
  };
}

export type ProdutoFormularioState = ReturnType<typeof useProdutoFormulario>;
