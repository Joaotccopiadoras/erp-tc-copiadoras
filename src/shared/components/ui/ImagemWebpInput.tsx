import { useRef, useState, type DragEvent } from "react";
import { ImagePlus, Loader2, RefreshCw, Trash2 } from "lucide-react";
import { Button } from "./button";
import { prepararImagemWebp, TIPOS_IMAGEM_ACEITOS, type ImagemWebp, type OpcoesWebp } from "@/shared/lib/imagem";

interface Props {
  /** Imagem nova escolhida e ainda não salva (o pai guarda o estado). */
  valor: ImagemWebp | null;
  /** URL da imagem já salva (ex.: URL assinada da miniatura/principal). */
  urlAtual?: string | null;
  onSelecionar: (imagem: ImagemWebp) => void;
  /** Remove a imagem nova (volta à salva) ou pede a remoção da salva. */
  onRemover: () => void;
  desabilitado?: boolean;
  opcoes?: OpcoesWebp;
  /** Altura da área de preview (classe Tailwind). */
  alturaClasse?: string;
  rotulo?: string;
}

/**
 * Escolha de imagem por clique ou arrastar e soltar, convertida no navegador
 * para WebP (principal + miniatura), com preview imediato, troca e remoção.
 * O upload fica com quem usa o componente.
 */
export function ImagemWebpInput({
  valor,
  urlAtual,
  onSelecionar,
  onRemover,
  desabilitado = false,
  opcoes,
  alturaClasse = "h-48",
  rotulo = "Foto",
}: Props) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [convertendo, setConvertendo] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const [arrastando, setArrastando] = useState(false);

  const preview = valor?.previewUrl ?? urlAtual ?? null;
  const bloqueado = desabilitado || convertendo;

  const processar = async (arquivo: File | undefined) => {
    if (!arquivo || bloqueado) return;
    setErro(null);
    setConvertendo(true);
    try {
      onSelecionar(await prepararImagemWebp(arquivo, opcoes));
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível ler a imagem.");
    } finally {
      setConvertendo(false);
      if (inputRef.current) inputRef.current.value = "";
    }
  };

  const soltar = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setArrastando(false);
    void processar(e.dataTransfer.files?.[0]);
  };

  return (
    <div className="space-y-2">
      <div
        role="button"
        tabIndex={bloqueado ? -1 : 0}
        aria-label={preview ? `Trocar ${rotulo.toLowerCase()}` : `Escolher ${rotulo.toLowerCase()}`}
        onClick={() => !bloqueado && inputRef.current?.click()}
        onKeyDown={(e) => {
          if ((e.key === "Enter" || e.key === " ") && !bloqueado) {
            e.preventDefault();
            inputRef.current?.click();
          }
        }}
        onDragOver={(e) => {
          e.preventDefault();
          if (!bloqueado) setArrastando(true);
        }}
        onDragLeave={() => setArrastando(false)}
        onDrop={soltar}
        className={`relative ${alturaClasse} w-full rounded-xl border-2 border-dashed flex items-center justify-center overflow-hidden transition-colors ${
          arrastando ? "border-indigo-400 bg-indigo-50" : "border-slate-200 bg-slate-50"
        } ${bloqueado ? "cursor-not-allowed opacity-70" : "cursor-pointer hover:border-indigo-300"}`}
      >
        {preview ? (
          <img src={preview} alt={rotulo} className="h-full w-full object-contain bg-white" />
        ) : (
          <div className="flex flex-col items-center gap-2 text-slate-400 text-center px-4">
            <ImagePlus className="w-8 h-8" />
            <span className="text-sm font-medium">Clique ou arraste uma imagem</span>
            <span className="text-[11px]">JPEG, PNG, WebP, GIF, BMP ou AVIF até 15 MB · salva em WebP</span>
          </div>
        )}
        {convertendo && (
          <div className="absolute inset-0 bg-white/80 flex items-center justify-center gap-2 text-sm text-slate-600">
            <Loader2 className="w-5 h-5 animate-spin" /> Convertendo para WebP...
          </div>
        )}
      </div>

      <input
        ref={inputRef}
        type="file"
        accept={TIPOS_IMAGEM_ACEITOS.join(",")}
        className="hidden"
        onChange={(e) => void processar(e.target.files?.[0])}
      />

      {preview && (
        <div className="flex gap-2">
          <Button type="button" variant="outline" size="sm" disabled={bloqueado} onClick={() => inputRef.current?.click()}>
            <RefreshCw className="w-4 h-4 mr-1" /> Trocar
          </Button>
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={bloqueado}
            onClick={onRemover}
            className="text-red-600 hover:text-red-700 hover:bg-red-50"
          >
            <Trash2 className="w-4 h-4 mr-1" /> Remover
          </Button>
          {valor && (
            <span className="text-[11px] text-slate-500 self-center">
              WebP {(valor.principal.size / 1024).toFixed(0)} KB · miniatura {(valor.miniatura.size / 1024).toFixed(0)} KB (não salva)
            </span>
          )}
        </div>
      )}

      {erro && <p className="text-xs text-red-700 bg-red-50 border border-red-100 rounded-md px-3 py-2">{erro}</p>}
    </div>
  );
}
