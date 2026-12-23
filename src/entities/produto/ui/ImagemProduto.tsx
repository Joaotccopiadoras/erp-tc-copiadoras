import { useState } from "react";
import { Package } from "lucide-react";

interface Props {
  url: string | null | undefined;
  nome: string;
  /** Classe de tamanho (padrão 48 px). */
  tamanhoClasse?: string;
}

/** Miniatura WebP do produto (URL assinada) com ícone quando não há imagem. */
export function ImagemProduto({ url, nome, tamanhoClasse = "w-12 h-12" }: Props) {
  const [falhou, setFalhou] = useState(false);
  return (
    <div
      className={`${tamanhoClasse} shrink-0 rounded-lg border border-slate-200 bg-white overflow-hidden flex items-center justify-center`}
    >
      {url && !falhou ? (
        <img src={url} alt={nome} loading="lazy" className="h-full w-full object-cover" onError={() => setFalhou(true)} />
      ) : (
        <Package className="w-1/2 h-1/2 text-slate-300" aria-hidden="true" />
      )}
    </div>
  );
}
