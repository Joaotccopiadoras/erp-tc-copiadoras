import { useMemo, useRef, useState } from "react";
import { AlertTriangle, Camera, Eye, ExternalLink, FileText, ImageOff, Loader2, Paperclip, Save, Search, Trash2, Upload } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Switch } from "@/shared/components/ui/switch";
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
import {
  CATEGORIA_ANEXO_LABEL,
  CATEGORIAS_ANEXO,
  TIPOS_ANEXO,
  buscarAnexosOrdem,
  descricaoAtivo,
  type CategoriaAnexo,
  type OsrAnexo,
  type OsrOrdemDetalhe,
} from "@/entities/osr";
import { useAnexosOsr } from "../model/useAnexosOsr";

interface Props {
  ordem: OsrOrdemDetalhe;
  /** OSR aberta: permite enviar e excluir. Ver é sempre permitido. */
  editavel: boolean;
}

const DICA_CATEGORIA: Record<CategoriaAnexo, string> = {
  INTERNO: "Uso interno: nunca aparece para o cliente.",
  ANTES_DEPOIS: "Registro do serviço (antes/depois).",
  LAUDO_DESCARTE: "Prova do descarte de um item: precisa estar vinculado a um item.",
};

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
  const [categoria, setCategoria] = useState<CategoriaAnexo>("INTERNO");
  const [mostrarCliente, setMostrarCliente] = useState(false);
  // Classificar/mostrar ao cliente continua permitido com a OSR concluída (o comprovante vem depois)
  const podeClassificar = ordem.status !== "Cancelada";
  const laudoSemItem = categoria === "LAUDO_DESCARTE" && destino === DA_ORDEM;

  const escolherCategoria = (c: CategoriaAnexo) => {
    setCategoria(c);
    // Fora de INTERNO, o padrão é mostrar ao cliente; INTERNO nunca mostra
    setMostrarCliente(c !== "INTERNO");
  };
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
    if (arquivos.length === 0 || laudoSemItem) return;
    enviar.mutate(
      {
        ordemId: ordem.id,
        tenantId: ordem.tenant_id,
        itemId: destino === DA_ORDEM ? null : destino,
        arquivos,
        legenda,
        categoria,
        exibirParaCliente: mostrarCliente,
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
          <div className="grid gap-2 sm:grid-cols-2">
            <div className="space-y-1 min-w-0">
              <label className="text-[11px] font-bold text-slate-600">Categoria</label>
              <Select value={categoria} onValueChange={(v) => escolherCategoria(v as CategoriaAnexo)}>
                <SelectTrigger className="bg-white h-10 min-w-0">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {CATEGORIAS_ANEXO.map((c) => (
                    <SelectItem key={c} value={c}>
                      {CATEGORIA_ANEXO_LABEL[c]}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
              <p className="text-[10px] text-slate-500">{DICA_CATEGORIA[categoria]}</p>
            </div>
            <label className="flex items-center justify-between gap-3 rounded-lg border bg-white px-3 h-10 sm:mt-[18px] min-w-0">
              <span className="text-xs font-semibold text-slate-700 flex items-center gap-1.5 min-w-0">
                <Eye className="w-3.5 h-3.5 shrink-0" />
                <span className="truncate">Mostrar ao cliente</span>
              </span>
              <Switch
                checked={mostrarCliente}
                onCheckedChange={setMostrarCliente}
                disabled={categoria === "INTERNO"}
                aria-label="Mostrar ao cliente no comprovante de entrega"
              />
            </label>
          </div>
          {laudoSemItem && (
            <p role="alert" className="text-[11px] text-amber-800 bg-amber-50 border border-amber-200 rounded p-2 flex gap-1.5">
              <AlertTriangle className="w-3.5 h-3.5 shrink-0 mt-px" /> Escolha o item em "Vincular a": o laudo de descarte
              precisa estar ligado a um item.
            </p>
          )}
          <div className="grid grid-cols-2 gap-2">
            <Button
              type="button"
              onClick={() => inputCamera.current?.click()}
              disabled={enviar.isPending || laudoSemItem}
              className="h-11 gap-2 bg-emerald-600 hover:bg-emerald-700"
            >
              {enviar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Camera className="w-4 h-4" />}
              Tirar foto
            </Button>
            <Button
              type="button"
              variant="outline"
              onClick={() => inputArquivo.current?.click()}
              disabled={enviar.isPending || laudoSemItem}
              className="h-11 gap-2"
            >
              <Upload className="w-4 h-4" /> Enviar arquivo
            </Button>
          </div>
          <p className="text-[11px] text-slate-500">
            Fotos são reduzidas antes do envio. Aceita JPEG, PNG, WebP e PDF até 10 MB. Só fotos marcadas "Mostrar ao
            cliente" entram no comprovante de entrega.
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
        podeClassificar={podeClassificar}
        rotuloItem={rotuloItem}
      />
    </div>
  );
}

function GradeAnexos({
  ordemId,
  filtro,
  editavel,
  podeClassificar,
  rotuloItem,
}: {
  ordemId: string;
  filtro: string | null | "todos";
  editavel: boolean;
  podeClassificar: boolean;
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
                  {a.exibir_para_cliente && (
                    <span
                      className="inline-flex items-center gap-0.5 mr-1 text-[9px] font-bold uppercase px-1.5 py-0.5 rounded border bg-emerald-50 text-emerald-700 border-emerald-200"
                      title="Aparece no comprovante de entrega"
                    >
                      <Eye className="w-2.5 h-2.5" /> Cliente
                    </span>
                  )}
                  {a.categoria !== "INTERNO" && (
                    <span
                      className={`inline-block text-[9px] font-bold uppercase px-1.5 py-0.5 rounded border ${
                        a.categoria === "LAUDO_DESCARTE"
                          ? "bg-red-50 text-red-700 border-red-200"
                          : "bg-sky-50 text-sky-700 border-sky-200"
                      }`}
                    >
                      {CATEGORIA_ANEXO_LABEL[a.categoria]}
                    </span>
                  )}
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
          {vendo && podeClassificar && (
            <ClassificarAnexo
              key={vendo.id}
              anexo={vendo}
              onSalvo={(categoria, exibir) => setVendo({ ...vendo, categoria, exibir_para_cliente: exibir })}
            />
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

/** Categoria e "Mostrar ao cliente" de um anexo já enviado. */
function ClassificarAnexo({
  anexo,
  onSalvo,
}: {
  anexo: OsrAnexo;
  onSalvo: (categoria: CategoriaAnexo, exibir: boolean) => void;
}) {
  const { classificar } = useAnexosOsr();
  const [categoria, setCategoria] = useState<CategoriaAnexo>(anexo.categoria);
  const [exibir, setExibir] = useState(anexo.exibir_para_cliente);
  const exibirFinal = categoria !== "INTERNO" && exibir;
  const mudou = categoria !== anexo.categoria || exibirFinal !== anexo.exibir_para_cliente;

  return (
    <div className="rounded-lg border bg-slate-50 p-2 flex flex-wrap items-end gap-2">
      <div className="space-y-1 min-w-0 flex-1 basis-40">
        <label className="text-[11px] font-bold text-slate-600">Categoria</label>
        <Select value={categoria} onValueChange={(v) => setCategoria(v as CategoriaAnexo)}>
          <SelectTrigger className="bg-white h-9 text-xs min-w-0">
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            {CATEGORIAS_ANEXO.map((c) => (
              <SelectItem key={c} value={c} disabled={c === "LAUDO_DESCARTE" && !anexo.item_id}>
                {CATEGORIA_ANEXO_LABEL[c]}
                {c === "LAUDO_DESCARTE" && !anexo.item_id ? " (só para anexo de item)" : ""}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
      </div>
      <label className="flex items-center gap-2 h-9 px-2 rounded border bg-white text-xs font-semibold text-slate-700">
        <Eye className="w-3.5 h-3.5" /> Mostrar ao cliente
        <Switch
          checked={exibirFinal}
          onCheckedChange={setExibir}
          disabled={categoria === "INTERNO"}
          aria-label="Mostrar ao cliente no comprovante de entrega"
        />
      </label>
      <Button
        size="sm"
        className="h-9 gap-1.5"
        disabled={!mudou || classificar.isPending}
        onClick={() =>
          classificar.mutate(
            { id: anexo.id, categoria, exibirParaCliente: exibirFinal },
            { onSuccess: () => onSalvo(categoria, exibirFinal) },
          )
        }
      >
        {classificar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />} Salvar
      </Button>
    </div>
  );
}
