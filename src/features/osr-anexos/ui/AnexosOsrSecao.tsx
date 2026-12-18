import { useMemo, useRef, useState } from "react";
import { Camera, ExternalLink, FileText, ImageOff, Loader2, Paperclip, Search, Trash2, Upload } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import {
  AlertDialog,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/shared/components/ui/alert-dialog";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { formatarDataHora } from "@/shared/lib/format";
import { buscarAnexosOrdem, descricaoAtivo, type OsrAnexo, type OsrOrdemDetalhe } from "@/entities/osr";
import { useAnexosOsr } from "../model/useAnexosOsr";
import { TIPOS_ANEXO } from "../api/anexos";

interface Props {
  ordem: OsrOrdemDetalhe;
  /** OSR aberta: permite enviar e excluir. Ver é sempre permitido. */
  editavel: boolean;
}

/** Valor do Select para "OSR inteira" (Radix não aceita valor vazio). */
const DA_ORDEM = "__ordem";
const TODOS = "__todos";

function tamanhoLegivel(bytes: number | null): string {
  if (!bytes) return "";
  return bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1).replace(".", ",")} MB` : `${Math.ceil(bytes / 1024)} KB`;
}

/** Anexos e fotos da OSR: envio (arquivo ou câmera do celular), miniaturas paginadas, visualização e exclusão. */
export function AnexosOsrSecao({ ordem, editavel }: Props) {
  const { enviar } = useAnexosOsr();
  const [destino, setDestino] = useState<string>(DA_ORDEM);
  const [legenda, setLegenda] = useState("");
  const [filtro, setFiltro] = useState<string>(TODOS);
  const inputCamera = useRef<HTMLInputElement>(null);
  const inputArquivo = useRef<HTMLInputElement>(null);

  const rotuloItem = (itemId: string | null) => {
    if (!itemId) return "OSR inteira";
    const idx = ordem.itens.findIndex((i) => i.id === itemId);
    return idx < 0 ? "Item removido" : `Item ${idx + 1} · ${descricaoAtivo(ordem.itens[idx].ativo)}`;
  };

  const aoEscolher = (e: React.ChangeEvent<HTMLInputElement>) => {
    const arquivos = Array.from(e.target.files ?? []);
    e.target.value = "";
    if (arquivos.length === 0) return;
    enviar.mutate(
      {
        ordemId: ordem.id,
        tenantId: ordem.tenant_id,
        itemId: destino === DA_ORDEM ? null : destino,
        arquivos,
        legenda,
      },
      { onSuccess: ({ enviados }) => enviados > 0 && setLegenda("") },
    );
  };

  return (
    <div className="bg-white border rounded-xl p-3 sm:p-4 space-y-3">
      <h3 className="text-xs font-black uppercase text-slate-500 flex items-center gap-2">
        <Paperclip className="w-4 h-4" /> Anexos e fotos
      </h3>

      {editavel && (
        <div className="rounded-lg border border-dashed border-slate-300 bg-slate-50 p-3 space-y-2">
          <div className="grid gap-2 sm:grid-cols-2">
            <div className="space-y-1 min-w-0">
              <label className="text-[11px] font-bold text-slate-600">Vincular a</label>
              <Select value={destino} onValueChange={setDestino}>
                <SelectTrigger className="bg-white h-10 min-w-0">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value={DA_ORDEM}>OSR inteira</SelectItem>
                  {ordem.itens.map((i) => (
                    <SelectItem key={i.id} value={i.id}>
                      {rotuloItem(i.id)}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
            <div className="space-y-1 min-w-0">
              <label className="text-[11px] font-bold text-slate-600">Legenda (opcional)</label>
              <Input
                value={legenda}
                onChange={(e) => setLegenda(e.target.value)}
                placeholder="Ex.: cilindro riscado"
                maxLength={200}
                className="bg-white h-10"
              />
            </div>
          </div>
          <div className="grid grid-cols-2 gap-2">
            <Button
              type="button"
              onClick={() => inputCamera.current?.click()}
              disabled={enviar.isPending}
              className="h-11 gap-2 bg-emerald-600 hover:bg-emerald-700"
            >
              {enviar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Camera className="w-4 h-4" />}
              Tirar foto
            </Button>
            <Button
              type="button"
              variant="outline"
              onClick={() => inputArquivo.current?.click()}
              disabled={enviar.isPending}
              className="h-11 gap-2"
            >
              <Upload className="w-4 h-4" /> Enviar arquivo
            </Button>
          </div>
          <p className="text-[11px] text-slate-500">
            Fotos são reduzidas antes do envio. Aceita JPEG, PNG, WebP e PDF até 10 MB.
          </p>
          {/* Celular: abre a câmera traseira direto */}
          <input ref={inputCamera} type="file" accept="image/*" capture="environment" className="hidden" onChange={aoEscolher} />
          <input
            ref={inputArquivo}
            type="file"
            accept={["image/*", ...TIPOS_ANEXO].join(",")}
            multiple
            className="hidden"
            onChange={aoEscolher}
          />
        </div>
      )}

      <div className="min-w-0 sm:max-w-xs">
        <Select value={filtro} onValueChange={setFiltro}>
          <SelectTrigger className="bg-white h-9 text-xs min-w-0">
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value={TODOS}>Todos os anexos</SelectItem>
            <SelectItem value={DA_ORDEM}>Só da OSR inteira</SelectItem>
            {ordem.itens.map((i) => (
              <SelectItem key={i.id} value={i.id}>
                {rotuloItem(i.id)}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
      </div>

      {/* key: trocar o filtro volta para a página 1 */}
      <GradeAnexos
        key={filtro}
        ordemId={ordem.id}
        filtro={filtro === TODOS ? "todos" : filtro === DA_ORDEM ? null : filtro}
        editavel={editavel}
        rotuloItem={rotuloItem}
      />
    </div>
  );
}

function GradeAnexos({
  ordemId,
  filtro,
  editavel,
  rotuloItem,
}: {
  ordemId: string;
  filtro: string | null | "todos";
  editavel: boolean;
  rotuloItem: (itemId: string | null) => string;
}) {
  const { excluir } = useAnexosOsr();
  const fetcher = useMemo(() => buscarAnexosOrdem(ordemId, filtro), [ordemId, filtro]);
  const busca = usePaginatedSearch<OsrAnexo>({ queryKey: ["osr", "anexos", ordemId, filtro ?? "ordem"], fetcher });
  const [vendo, setVendo] = useState<OsrAnexo | null>(null);
  const [excluindo, setExcluindo] = useState<OsrAnexo | null>(null);

  const abrir = (a: OsrAnexo) => {
    if (a.mime_type === "application/pdf") {
      if (a.url) window.open(a.url, "_blank", "noopener");
    } else setVendo(a);
  };

  return (
    <div className="space-y-2">
      <div className="relative">
        <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
        <Input
          value={busca.termo}
          onChange={(e) => busca.setTermo(e.target.value)}
          placeholder="Buscar por nome ou legenda..."
          className="pl-9 h-9 bg-white text-sm"
        />
      </div>

      {busca.rows.length === 0 ? (
        <p className="py-6 text-center text-xs text-slate-400">
          {busca.carregando ? <Loader2 className="w-4 h-4 animate-spin mx-auto" /> : "Nenhum anexo."}
        </p>
      ) : (
        <div className="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 gap-2">
          {busca.rows.map((a) => {
            const pdf = a.mime_type === "application/pdf";
            return (
              <div key={a.id} className="rounded-lg border bg-slate-50 overflow-hidden flex flex-col min-w-0">
                <button
                  type="button"
                  onClick={() => abrir(a)}
                  className="aspect-square bg-slate-100 flex items-center justify-center overflow-hidden"
                  title={pdf ? "Abrir PDF" : "Ampliar"}
                >
                  {pdf ? (
                    <FileText className="w-10 h-10 text-red-500" />
                  ) : a.url ? (
                    <img src={a.url} alt={a.legenda || a.nome_arquivo} loading="lazy" className="w-full h-full object-cover" />
                  ) : (
                    <ImageOff className="w-8 h-8 text-slate-400" />
                  )}
                </button>
                <div className="p-1.5 space-y-0.5 min-w-0">
                  <p className="text-[11px] font-semibold text-slate-700 truncate" title={a.legenda || a.nome_arquivo}>
                    {a.legenda || a.nome_arquivo}
                  </p>
                  <p className="text-[10px] text-slate-500 truncate">{rotuloItem(a.item_id)}</p>
                  <div className="flex items-center justify-between gap-1">
                    <span className="text-[10px] text-slate-400 truncate">{formatarDataHora(a.criado_em)}</span>
                    {editavel && (
                      <button
                        type="button"
                        onClick={() => setExcluindo(a)}
                        className="p-1 rounded text-red-600 hover:bg-red-50 shrink-0"
                        title="Excluir anexo"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                      </button>
                    )}
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {busca.total > 0 && (
        <div className="flex items-center justify-between text-xs text-slate-500">
          <span>
            Página <strong className="text-slate-800">{busca.pagina + 1}</strong> de {busca.totalPaginas} · {busca.total}{" "}
            anexo(s)
          </span>
          <div className="flex gap-2">
            <Button variant="outline" size="sm" onClick={busca.paginaAnterior} disabled={busca.pagina === 0 || busca.carregando}>
              Anterior
            </Button>
            <Button
              variant="outline"
              size="sm"
              onClick={busca.proximaPagina}
              disabled={busca.pagina >= busca.totalPaginas - 1 || busca.carregando}
            >
              Próxima
            </Button>
          </div>
        </div>
      )}

      <Dialog open={!!vendo} onOpenChange={(v) => !v && setVendo(null)}>
        <DialogContent className="max-w-[calc(100vw-1rem)] sm:max-w-3xl p-3 sm:p-4">
          <DialogHeader>
            <DialogTitle className="text-sm truncate pr-6">{vendo?.legenda || vendo?.nome_arquivo}</DialogTitle>
            <DialogDescription className="text-xs">
              {vendo && `${rotuloItem(vendo.item_id)} · ${formatarDataHora(vendo.criado_em)} · ${vendo.criado_por ?? ""} ${tamanhoLegivel(vendo.tamanho_bytes)}`}
            </DialogDescription>
          </DialogHeader>
          {vendo?.url && (
            <div className="space-y-2">
              <img src={vendo.url} alt={vendo.legenda || vendo.nome_arquivo} className="max-h-[70vh] w-full object-contain rounded bg-slate-100" />
              <a
                href={vendo.url}
                target="_blank"
                rel="noopener noreferrer"
                className="text-xs font-semibold text-indigo-700 hover:underline inline-flex items-center gap-1"
              >
                <ExternalLink className="w-3 h-3" /> Abrir em tamanho original
              </a>
            </div>
          )}
        </DialogContent>
      </Dialog>

      <AlertDialog open={!!excluindo} onOpenChange={(v) => !v && !excluir.isPending && setExcluindo(null)}>
        <AlertDialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-md">
          <AlertDialogHeader>
            <AlertDialogTitle>Excluir anexo?</AlertDialogTitle>
            <AlertDialogDescription>
              {excluindo?.legenda || excluindo?.nome_arquivo}. O arquivo será apagado definitivamente.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={excluir.isPending}>Cancelar</AlertDialogCancel>
            <Button
              variant="destructive"
              disabled={excluir.isPending}
              onClick={() => excluindo && excluir.mutate(excluindo, { onSuccess: () => setExcluindo(null) })}
              className="gap-2"
            >
              {excluir.isPending && <Loader2 className="w-4 h-4 animate-spin" />} Excluir
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
