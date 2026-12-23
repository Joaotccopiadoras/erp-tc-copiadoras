import { useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { ChevronLeft, ChevronRight, Loader2, Search, Star, ThumbsDown, ThumbsUp, Trash2 } from "lucide-react";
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
import { Input } from "@/shared/components/ui/input";
import { Label } from "@/shared/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Textarea } from "@/shared/components/ui/textarea";
import { toast } from "@/shared/hooks/use-toast";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarData } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  ASPECTOS_AVALIACAO,
  buscarAvaliacoesProduto,
  excluirAvaliacao,
  registrarAvaliacao,
  resumirAvaliacoesProduto,
  usePermissaoAutor,
  type AvaliacaoProduto,
} from "@/entities/produto";

const NENHUM = "__nenhum__";

function Estrelas({ nota, tamanho = "w-4 h-4" }: { nota: number; tamanho?: string }) {
  return (
    <span className="inline-flex" aria-label={`Nota ${nota} de 5`}>
      {[1, 2, 3, 4, 5].map((n) => (
        <Star key={n} className={`${tamanho} ${n <= Math.round(nota) ? "fill-amber-400 text-amber-400" : "text-slate-300"}`} />
      ))}
    </span>
  );
}

interface Props {
  produtoId: string;
  /** Fabricante, para dar contexto ao resumo. */
  fabricante?: string | null;
}

/** Resenhas de qualidade do produto: resumo, registro e lista paginada (15). */
export function AvaliacoesProduto({ produtoId, fabricante }: Props) {
  const qc = useQueryClient();
  const permissao = usePermissaoAutor();
  const [nota, setNota] = useState(0);
  const [aspecto, setAspecto] = useState("");
  const [lote, setLote] = useState("");
  const [recomendado, setRecomendado] = useState<boolean | null>(null);
  const [comentario, setComentario] = useState("");
  const [excluindo, setExcluindo] = useState<AvaliacaoProduto | null>(null);

  const resumo = useQuery({ queryKey: ["produtos", "avaliacoes", produtoId, "resumo"], queryFn: () => resumirAvaliacoesProduto(produtoId) });
  const fetcher = useMemo(() => buscarAvaliacoesProduto(produtoId), [produtoId]);
  const lista = usePaginatedSearch<AvaliacaoProduto>({ queryKey: ["produtos", "avaliacoes", produtoId, "lista"], fetcher });

  const invalidar = () => qc.invalidateQueries({ queryKey: ["produtos"] });

  const registrar = useMutation({
    mutationFn: () =>
      registrarAvaliacao({
        produto_id: produtoId,
        nota,
        aspecto: aspecto || null,
        lote: lote.trim() || null,
        comentario: comentario.trim() || null,
        recomendado,
      }),
    onSuccess: () => {
      toast({ title: "Resenha registrada", description: "Obrigado por avaliar a qualidade deste item." });
      setNota(0);
      setAspecto("");
      setLote("");
      setRecomendado(null);
      setComentario("");
      invalidar();
    },
    onError: (e) => toast({ title: "Não foi possível registrar", description: mensagemErro(e), variant: "destructive" }),
  });

  const excluir = useMutation({
    mutationFn: (id: string) => excluirAvaliacao(id),
    onSuccess: () => {
      toast({ title: "Resenha excluída" });
      setExcluindo(null);
      invalidar();
    },
    onError: (e) => toast({ title: "Não foi possível excluir", description: mensagemErro(e), variant: "destructive" }),
  });

  const r = resumo.data;
  const maxBarra = Math.max(1, ...(r?.distribuicao ?? [0]));

  return (
    <div className="space-y-6">
      <section className="grid gap-4 md:grid-cols-[220px_1fr] rounded-xl border border-slate-200 bg-slate-50 p-4">
        <div className="text-center md:text-left space-y-1">
          <p className="text-xs font-bold uppercase tracking-widest text-slate-500">Nota média</p>
          {resumo.isLoading ? (
            <Loader2 className="w-5 h-5 animate-spin text-slate-400" />
          ) : r?.media == null ? (
            <p className="text-sm text-slate-500 italic">Ainda sem resenhas.</p>
          ) : (
            <>
              <p className="text-4xl font-black text-slate-800">{r.media.toLocaleString("pt-BR", { minimumFractionDigits: 1 })}</p>
              <Estrelas nota={r.media} />
              <p className="text-xs text-slate-500">
                {r.total} resenha(s){fabricante ? ` · ${fabricante}` : ""}
              </p>
              {r.opinaram > 0 && (
                <p className="text-xs text-emerald-700 font-semibold">{Math.round((r.recomendam / r.opinaram) * 100)}% recomendam</p>
              )}
            </>
          )}
        </div>
        {r && r.total > 0 && (
          <div className="space-y-1">
            {[5, 4, 3, 2, 1].map((n) => (
              <div key={n} className="flex items-center gap-2 text-xs">
                <span className="w-3 text-slate-600">{n}</span>
                <Star className="w-3 h-3 fill-amber-400 text-amber-400" />
                <div className="flex-1 h-2 rounded-full bg-slate-200 overflow-hidden">
                  <div className="h-full bg-amber-400" style={{ width: `${(r.distribuicao[n - 1] / maxBarra) * 100}%` }} />
                </div>
                <span className="w-6 text-right text-slate-500">{r.distribuicao[n - 1]}</span>
              </div>
            ))}
          </div>
        )}
      </section>

      <section className="rounded-xl border border-slate-200 bg-white p-4 space-y-4">
        <h3 className="font-bold text-slate-800">Nova resenha</h3>
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <div className="space-y-1.5">
            <Label className="text-xs font-semibold text-slate-600">Nota *</Label>
            <div className="flex gap-1" role="radiogroup" aria-label="Nota de 1 a 5">
              {[1, 2, 3, 4, 5].map((n) => (
                <button
                  key={n}
                  type="button"
                  role="radio"
                  aria-checked={nota === n}
                  aria-label={`${n} estrela(s)`}
                  onClick={() => setNota(n)}
                  className="p-0.5"
                >
                  <Star className={`w-7 h-7 ${n <= nota ? "fill-amber-400 text-amber-400" : "text-slate-300 hover:text-amber-300"}`} />
                </button>
              ))}
            </div>
          </div>
          <div className="space-y-1.5">
            <Label className="text-xs font-semibold text-slate-600">Aspecto</Label>
            <Select value={aspecto || NENHUM} onValueChange={(v) => setAspecto(v === NENHUM ? "" : v)}>
              <SelectTrigger>
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value={NENHUM}>Não informado</SelectItem>
                {ASPECTOS_AVALIACAO.map((a) => (
                  <SelectItem key={a} value={a}>
                    {a}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="av-lote" className="text-xs font-semibold text-slate-600">
              Lote
            </Label>
            <Input id="av-lote" maxLength={60} value={lote} onChange={(e) => setLote(e.target.value)} placeholder="Opcional" />
          </div>
          <div className="space-y-1.5">
            <Label className="text-xs font-semibold text-slate-600">Recomenda?</Label>
            <div className="flex gap-1">
              <Button
                type="button"
                size="sm"
                variant={recomendado === true ? "default" : "outline"}
                onClick={() => setRecomendado(recomendado === true ? null : true)}
                className="gap-1"
              >
                <ThumbsUp className="w-4 h-4" /> Sim
              </Button>
              <Button
                type="button"
                size="sm"
                variant={recomendado === false ? "destructive" : "outline"}
                onClick={() => setRecomendado(recomendado === false ? null : false)}
                className="gap-1"
              >
                <ThumbsDown className="w-4 h-4" /> Não
              </Button>
            </div>
          </div>
        </div>
        <div className="space-y-1.5">
          <Label htmlFor="av-com" className="text-xs font-semibold text-slate-600">
            Comentário
          </Label>
          <Textarea
            id="av-com"
            rows={3}
            maxLength={2000}
            value={comentario}
            onChange={(e) => setComentario(e.target.value)}
            placeholder="Ex.: manchou após 5 mil páginas; encaixe perfeito na MP 4055."
          />
        </div>
        <div className="flex justify-end">
          <Button onClick={() => registrar.mutate()} disabled={nota === 0 || registrar.isPending}>
            {registrar.isPending && <Loader2 className="w-4 h-4 mr-2 animate-spin" />} Registrar resenha
          </Button>
        </div>
      </section>

      <section className="space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h3 className="font-bold text-slate-800">Resenhas</h3>
          <div className="relative w-full sm:w-72">
            <Search className="w-4 h-4 absolute left-2.5 top-2.5 text-slate-400" />
            <Input value={lista.termo} onChange={(e) => lista.setTermo(e.target.value)} placeholder="Comentário, aspecto ou lote" className="pl-8 h-9" />
          </div>
        </div>
        {lista.erro ? (
          <p className="text-sm text-red-700">{mensagemErro(lista.erro)}</p>
        ) : lista.carregando && lista.rows.length === 0 ? (
          <Loader2 className="w-5 h-5 animate-spin text-slate-400" />
        ) : lista.rows.length === 0 ? (
          <p className="text-sm text-slate-400 italic">Nenhuma resenha encontrada.</p>
        ) : (
          <ul className="space-y-2">
            {lista.rows.map((a) => (
              <li key={a.id} className="rounded-lg border border-slate-200 bg-white p-3 space-y-1.5">
                <div className="flex flex-wrap items-center gap-2">
                  <Estrelas nota={a.nota} />
                  {a.aspecto && <span className="text-[11px] font-semibold text-indigo-700 bg-indigo-50 border border-indigo-100 rounded px-1.5">{a.aspecto}</span>}
                  {a.lote && <span className="text-[11px] text-slate-500">Lote {a.lote}</span>}
                  {a.recomendado === true && (
                    <span className="text-[11px] text-emerald-700 inline-flex items-center gap-1">
                      <ThumbsUp className="w-3 h-3" /> Recomenda
                    </span>
                  )}
                  {a.recomendado === false && (
                    <span className="text-[11px] text-red-700 inline-flex items-center gap-1">
                      <ThumbsDown className="w-3 h-3" /> Não recomenda
                    </span>
                  )}
                  <span className="ml-auto text-[11px] text-slate-500">
                    {permissao.autor(a.criado_por)} · {formatarData(a.criado_em)}
                  </span>
                  {permissao.podeExcluir(a.criado_por) && (
                    <Button
                      type="button"
                      variant="ghost"
                      size="sm"
                      className="h-7 px-2 text-red-600 hover:text-red-700"
                      onClick={() => setExcluindo(a)}
                      aria-label="Excluir resenha"
                    >
                      <Trash2 className="w-4 h-4" />
                    </Button>
                  )}
                </div>
                {a.comentario && <p className="text-sm text-slate-700 whitespace-pre-line">{a.comentario}</p>}
              </li>
            ))}
          </ul>
        )}
        <div className="flex items-center justify-between text-xs text-slate-500">
          <span>
            {lista.total} resenha(s) · Página {lista.pagina + 1} de {lista.totalPaginas}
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

      <AlertDialog open={excluindo !== null} onOpenChange={(o) => !o && !excluir.isPending && setExcluindo(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Excluir esta resenha?</AlertDialogTitle>
            <AlertDialogDescription>
              A resenha de nota {excluindo?.nota} deixa de contar na média do produto. Esta ação não pode ser desfeita.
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
