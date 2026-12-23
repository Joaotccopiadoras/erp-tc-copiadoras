import { useQuery } from "@tanstack/react-query";
import { ImagemWebpInput } from "@/shared/components/ui/ImagemWebpInput";
import { urlAssinadaCatalogo, type ProdutoFicha } from "@/entities/produto";
import type { ProdutoFormularioState } from "../model/useProdutoFormulario";

interface Props {
  estado: ProdutoFormularioState;
  ficha: ProdutoFicha | null;
}

/**
 * Imagem do produto: convertida para WebP no navegador e enviada ao salvar
 * (bucket privado log-catalogo). A antiga vai para a lixeira e é apagada.
 */
export function AbaMidia({ estado, ficha }: Props) {
  const { imagemNova, setImagemNova, removerImagem, setRemoverImagem } = estado;
  const url = useQuery({
    queryKey: ["produtos", "imagem", ficha?.imagem_path],
    queryFn: () => urlAssinadaCatalogo(ficha?.imagem_path),
    enabled: !!ficha?.imagem_path,
    staleTime: 30 * 60 * 1000,
  });
  const urlAtual = removerImagem ? null : (url.data ?? null);

  return (
    <div className="grid gap-6 md:grid-cols-[minmax(0,420px)_1fr]">
      <ImagemWebpInput
        rotulo="Imagem do produto"
        alturaClasse="h-72"
        valor={imagemNova}
        urlAtual={urlAtual}
        onSelecionar={(img) => setImagemNova(img)}
        onRemover={() => {
          if (imagemNova) setImagemNova(null);
          else if (ficha?.imagem_path) setRemoverImagem(true);
        }}
      />
      <div className="text-sm text-slate-600 space-y-2">
        <p>A imagem é convertida para WebP (1200 px, mais uma miniatura de 320 px) antes do envio.</p>
        <p>Ela só é enviada quando você salvar a ficha. Trocar ou remover apaga o arquivo anterior do armazenamento.</p>
        {imagemNova && <p className="text-indigo-700 font-medium">Nova imagem pronta: salve para enviar.</p>}
        {removerImagem && !imagemNova && (
          <p className="text-amber-700 font-medium">
            A imagem será removida ao salvar.{" "}
            <button type="button" className="underline" onClick={() => setRemoverImagem(false)}>
              Desfazer
            </button>
          </p>
        )}
      </div>
    </div>
  );
}
