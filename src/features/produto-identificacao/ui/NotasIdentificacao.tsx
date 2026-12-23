import { useEffect, useMemo, useRef, useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { ChevronLeft, ChevronRight, Lightbulb, Loader2, Search, Trash2 } from "lucide-react";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/shared/components/ui/alert-dialog";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { ImagemWebpInput } from "@/shared/components/ui/ImagemWebpInput";
import { Input } from "@/shared/components/ui/input";
import { Label } from "@/shared/components/ui/label";
import { Textarea } from "@/shared/components/ui/textarea";
import { toast } from "@/shared/hooks/use-toast";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarDataHora } from "@/shared/lib/format";
import type { ImagemWebp } from "@/shared/lib/imagem";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  buscarNotasIdentificacao,
  descartarUploadsCatalogo,
  enviarFotoIdentificacao,
  excluirNotaIdentificacao,
  limparLixeiraCatalogo,
  registrarNotaIdentificacao,
  usePermissaoAutor,
  type NotaIdentificacao,
} from "@/entities/produto";

interface Props {
  produto: { id: string; tenant_id: string };
}

/**
 * Notas colaborativas de identificação física (ex.: "engrenagem 59 dentes = D203"),
 * com foto WebP opcional no bucket privado; 15 por página com busca no texto.
 */
export function NotasIdentificacao({ produto }: Props) {
  const qc = useQueryClient();
  const permissao = usePermissaoAutor();
  const [texto, setTexto] = useState("");
  const [foto, setFotoState] = useState<ImagemWebp | null>(null);
  const [ampliada, setAmpliada] = useState<NotaIdentificacao | null>(null);
  const [excluindo, setExcluindo] = useState<NotaIdentificacao | null>(null);
  const previewRef = useRef<string | null>(null);

  const fetcher = useMemo(() => buscarNotasIdentificacao(produto.id), [produto.id]);
  const lista = usePaginatedSearch<NotaIdentificacao>({ queryKey: ["produtos", "identificacao", produto.id], fetcher });

  const setFoto = (img: ImagemWebp | null) => {
    if (previewRef.current) URL.revokeObjectURL(previewRef.current);
    previewRef.current = img?.previewUrl ?? null;
    setFotoState(img);
  };

  useEffect(
    () => () => {
      if (previewRef.current) URL.revokeObjectURL(previewRef.current);
    },
    [],
  );

  const textoValido = texto.trim().length >= 3;

  const registrar = useMutation({
    mutationFn: async () => {
      let caminho: string | null = null;
      if (foto) caminho = await enviarFotoIdentificacao(produto, foto);
      try {
        await registrarNotaIdentificacao({ produto_id: produto.id, nota: texto.trim(), foto_path: caminho });
      } catch (e) {
        if (caminho) await descartarUploadsCatalogo([caminho]).catch(() => undefined);
        throw e;
      }
    },
    onSuccess: () => {
      toast({ title: "Nota registrada", description: "A dica fica visível para toda a equipe." });
      setTexto("");
      setFoto(null);
      qc.invalidateQueries({ queryKey: ["produtos", "identificacao", produto.id] });
    },
    onError: (e) => toast({ title: "Não foi possível registrar", description: mensagemErro(e), variant: "destructive" }),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const foto = await excluirNotaIdentificacao(id);
      // A foto já foi para a lixeira pelo gatilho; apaga do Storage agora (falha fica para a próxima limpeza).
      if (foto) await limparLixeiraCatalogo([foto]).catch(() => 0);
    },
    onSuccess: () => {
      toast({ title: "Nota excluída" });
      setExcluindo(null);
      qc.invalidateQueries({ queryKey: ["produtos", "identificacao", produto.id] });
    },
    onError: (e) => toast({ title: "Não foi possível excluir", description: mensagemErro(e), variant: "destructive" }),
  });

  return (
    <div className="space-y-6">
      <section className="rounded-xl border border-slate-200 bg-white p-4 space-y-4">
        <h3 className="font-bold text-slate-800 flex items-center gap-2">
          <Lightbulb className="w-4 h-4 text-amber-500" /> Nova nota de identificação
        </h3>
        <div className="grid gap-4 md:grid-cols-[minmax(0,1fr)_260px]">
          <div className="space-y-1.5">
            <Label htmlFor="id-nota" className="text-xs font-semibold text-slate-600">
              Como reconhecer esta peça *
            </Label>
            <Textarea
              id="id-nota"
              rows={6}
              maxLength={2000}
              value={texto}
              onChange={(e) => setTexto(e.target.value)}
              placeholder="Ex.: engrenagem de 59 dentes = D203; a versão D202 tem 57 dentes e aba lateral."
            />
            <p className="text-[11px] text-slate-500">{texto.trim().length}/2000 · mínimo 3 caracteres</p>
          </div>
          <ImagemWebpInput
            rotulo="Foto (opcional)"
            alturaClasse="h-40"
            valor={foto}
            onSelecionar={(img) => setFoto(img)}
            onRemover={() => setFoto(null)}
            desabilitado={registrar.isPending}
          />
        </div>
        <div className="flex justify-end">
          <Button onClick={() => registrar.mutate()} disabled={!textoValido || registrar.isPending}>
            {registrar.isPending && <Loader2 className="w-4 h-4 mr-2 animate-spin" />} Registrar nota
          </Button>
        </div>
      </section>

      <section className="space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h3 className="font-bold text-slate-800">Notas da equipe</h3>
          <div className="relative w-full sm:w-72">
            <Search className="w-4 h-4 absolute left-2.5 top-2.5 text-slate-400" />
            <Input value={lista.termo} onChange={(e) => lista.setTermo(e.target.value)} placeholder="Buscar nas notas" className="pl-8 h-9" />
          </div>
        </div>
        {lista.erro ? (
          <p className="text-sm text-red-700">{mensagemErro(lista.erro)}</p>
        ) : lista.carregando && lista.rows.length === 0 ? (
          <Loader2 className="w-5 h-5 animate-spin text-slate-400" />
        ) : lista.rows.length === 0 ? (
          <p className="text-sm text-slate-400 italic">Nenhuma nota registrada.</p>
        ) : (
          <ul className="space-y-2">
            {lista.rows.map((n) => (
              <li key={n.id} className="flex gap-3 rounded-lg border border-slate-200 bg-white p-3">
                {n.fotoUrl ? (
                  <button
                    type="button"
                    onClick={() => setAmpliada(n)}
                    className="shrink-0 rounded-md overflow-hidden border border-slate-200 hover:ring-2 hover:ring-indigo-300"
                    aria-label="Ampliar foto"
                  >
                    <img src={n.fotoUrl} alt="Foto da nota de identificação" className="w-20 h-20 object-cover" loading="lazy" />
                  </button>
                ) : n.foto_path ? (
                  <div className="w-20 h-20 shrink-0 rounded-md border border-dashed border-slate-200 bg-slate-50 text-[10px] text-slate-400 flex items-center justify-center text-center p-1">
                    Foto indisponível
                  </div>
                ) : null}
                <div className="min-w-0 flex-1 space-y-1">
                  <p className="text-sm text-slate-800 whitespace-pre-line break-words">{n.nota}</p>
                  <p className="text-[11px] text-slate-500">
                    {permissao.autor(n.criado_por)} · {formatarDataHora(n.criado_em)}
                  </p>
                </div>
                {permissao.podeExcluir(n.criado_por) && (
                  <Button
                    type="button"
                    variant="ghost"
                    size="sm"
                    className="h-8 px-2 text-red-600 hover:text-red-700 self-start"
                    onClick={() => setExcluindo(n)}
                    aria-label="Excluir nota"
                  >
                    <Trash2 className="w-4 h-4" />
                  </Button>
                )}
              </li>
            ))}
          </ul>
        )}
        <div className="flex items-center justify-between text-xs text-slate-500">
          <span>
            {lista.total} nota(s) · Página {lista.pagina + 1} de {lista.totalPaginas}
          </span>
          <div className="flex gap-2">
            <Button variant="outline" size="sm" onClick={lista.paginaAnterior} disabled={lista.pagina === 0 || lista.carregando}>
              <ChevronLeft className="w-4 h-4" /> Anterior
            </Button>
            <Button variant="outline" size="sm" onClick={lista.proximaPagina} disabled={lista.pagina + 1 >= lista.totalPaginas || lista.carregando}>
              Próxima <ChevronRight className="w-4 h-4" />
            </Button>
          </div>
        </div>
      </section>

      <Dialog open={ampliada !== null} onOpenChange={(o) => !o && setAmpliada(null)}>
        <DialogContent className="max-w-3xl">
          <DialogHeader>
            <DialogTitle>Foto da nota</DialogTitle>
            <DialogDescription className="line-clamp-2">{ampliada?.nota}</DialogDescription>
          </DialogHeader>
          {ampliada?.fotoUrl && (
            <img src={ampliada.fotoUrl} alt="Foto ampliada da nota de identificação" className="w-full max-h-[70vh] object-contain rounded-md bg-slate-50" />
          )}
        </DialogContent>
      </Dialog>

      <AlertDialog open={excluindo !== null} onOpenChange={(o) => !o && !excluir.isPending && setExcluindo(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Excluir esta nota?</AlertDialogTitle>
            <AlertDialogDescription>
              {excluindo?.foto_path ? "A nota e a foto serão apagadas. " : "A nota será apagada. "}Esta ação não pode ser desfeita.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={excluir.isPending}>Cancelar</AlertDialogCancel>
            <AlertDialogAction
              onClick={(e) => {
                e.preventDefault();
                if (excluindo) excluir.mutate(excluindo.id);
              }}
              disabled={excluir.isPending}
              className="bg-red-600 hover:bg-red-700"
            >
              {excluir.isPending && <Loader2 className="w-4 h-4 mr-2 animate-spin" />} Excluir
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
