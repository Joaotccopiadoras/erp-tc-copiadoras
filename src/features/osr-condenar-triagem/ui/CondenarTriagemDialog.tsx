import { useMemo, useRef, useState } from "react";
import { Camera, FileText, ImageOff, Loader2, ShieldX, Upload } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Textarea } from "@/shared/components/ui/textarea";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/shared/components/ui/dialog";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import {
  MIN_MOTIVO_CONDENACAO,
  TIPOS_ANEXO,
  buscarAnexosOrdem,
  descricaoAtivo,
  type OsrAnexo,
  type OsrItem,
  type OsrOrdemDetalhe,
} from "@/entities/osr";
import { useCondenarTriagem } from "../model/useCondenarTriagem";

interface Props {
  ordem: Pick<OsrOrdemDetalhe, "id" | "tenant_id" | "status">;
  item: OsrItem;
}

/**
 * Triagem rápida: condena o item antes (ou no começo) do recondicionamento.
 * Exige ao menos uma foto do laudo de descarte; o tempo não é cobrado.
 */
export function CondenarTriagemDialog({ ordem, item }: Props) {
  const [aberto, setAberto] = useState(false);
  const [motivo, setMotivo] = useState("");
  const [mostrarAoCliente, setMostrarAoCliente] = useState(true);
  const inputCamera = useRef<HTMLInputElement>(null);
  const inputArquivo = useRef<HTMLInputElement>(null);
  const { enviarLaudo, condenar } = useCondenarTriagem();

  const fetcher = useMemo(() => buscarAnexosOrdem(ordem.id, item.id, "LAUDO_DESCARTE"), [ordem.id, item.id]);
  const laudos = usePaginatedSearch<OsrAnexo>({
    queryKey: ["osr", "anexos", ordem.id, "laudo", item.id],
    fetcher,
    enabled: aberto,
  });

  if (item.status !== "Pendente" && item.status !== "Em Andamento") return null;
  if (ordem.status !== "Pendente" && ordem.status !== "Em Andamento") return null;

  const ocupado = enviarLaudo.isPending || condenar.isPending;
  const motivoValido = motivo.trim().length >= MIN_MOTIVO_CONDENACAO;
  const temLaudo = laudos.total > 0;

  const aoEscolher = (e: React.ChangeEvent<HTMLInputElement>) => {
    const arquivos = Array.from(e.target.files ?? []);
    e.target.value = "";
    if (arquivos.length === 0) return;
    enviarLaudo.mutate({
      ordemId: ordem.id,
      tenantId: ordem.tenant_id,
      itemId: item.id,
      arquivos,
      exibirParaCliente: mostrarAoCliente,
    });
  };

  return (
    <>
      <Button
        size="sm"
        variant="outline"
        onClick={() => {
          setMotivo("");
          setAberto(true);
        }}
        className="h-7 text-[11px] gap-1 text-red-700 border-red-200 hover:bg-red-50"
      >
        <ShieldX className="w-3 h-3" /> Condenar na triagem
      </Button>

      <Dialog open={aberto} onOpenChange={(v) => !ocupado && setAberto(v)}>
        <DialogContent className="max-w-[calc(100vw-1rem)] sm:max-w-lg p-4 max-h-[90vh] overflow-y-auto">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-red-700">
              <ShieldX className="w-5 h-5" /> Condenar na triagem
            </DialogTitle>
            <DialogDescription>
              {descricaoAtivo(item.ativo)}. O item e o ativo ficam como Descartado para reciclagem. O tempo não é
              cobrado; insumos já lançados continuam no custo. Esta ação não pode ser desfeita.
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-3">
            <div className="rounded-lg border border-dashed border-red-200 bg-red-50/40 p-3 space-y-2">
              <p className="text-[11px] font-bold uppercase text-red-800">1. Foto do laudo de descarte *</p>
              <div className="grid grid-cols-2 gap-2">
                <Button
                  type="button"
                  onClick={() => inputCamera.current?.click()}
                  disabled={ocupado}
                  className="h-11 gap-2 bg-red-600 hover:bg-red-700 text-white"
                >
                  {enviarLaudo.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Camera className="w-4 h-4" />}
                  Tirar foto
                </Button>
                <Button
                  type="button"
                  variant="outline"
                  onClick={() => inputArquivo.current?.click()}
                  disabled={ocupado}
                  className="h-11 gap-2 bg-white"
                >
                  <Upload className="w-4 h-4" /> Enviar arquivo
                </Button>
              </div>
              <label className="flex items-center gap-2 text-xs text-slate-700">
                <input
                  type="checkbox"
                  checked={mostrarAoCliente}
                  onChange={(e) => setMostrarAoCliente(e.target.checked)}
                  className="h-4 w-4"
                />
                Mostrar ao cliente no comprovante de entrega
              </label>
              <input ref={inputCamera} type="file" accept="image/*" capture="environment" className="hidden" onChange={aoEscolher} />
              <input
                ref={inputArquivo}
                type="file"
                accept={["image/*", ...TIPOS_ANEXO].join(",")}
                multiple
                className="hidden"
                onChange={aoEscolher}
              />

              {laudos.carregando && laudos.rows.length === 0 ? (
                <Loader2 className="w-4 h-4 animate-spin mx-auto text-slate-400" />
              ) : laudos.rows.length === 0 ? (
                <p className="text-xs text-red-700">Nenhuma foto do laudo ainda.</p>
              ) : (
                <div className="grid grid-cols-4 gap-1.5">
                  {laudos.rows.map((a) => (
                    <a
                      key={a.id}
                      href={a.url ?? undefined}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="aspect-square rounded border bg-white overflow-hidden flex items-center justify-center"
                      title={a.nome_arquivo}
                    >
                      {a.mime_type === "application/pdf" ? (
                        <FileText className="w-6 h-6 text-red-500" />
                      ) : a.url ? (
                        <img src={a.url} alt={a.nome_arquivo} loading="lazy" className="w-full h-full object-cover" />
                      ) : (
                        <ImageOff className="w-5 h-5 text-slate-400" />
                      )}
                    </a>
                  ))}
                </div>
              )}
              {laudos.total > 0 && (
                <div className="flex items-center justify-between text-[11px] text-slate-500">
                  <span>
                    {laudos.total} foto(s) · página {laudos.pagina + 1} de {laudos.totalPaginas}
                  </span>
                  {laudos.totalPaginas > 1 && (
                    <div className="flex gap-1">
                      <Button
                        size="sm"
                        variant="outline"
                        className="h-6 text-[11px]"
                        onClick={laudos.paginaAnterior}
                        disabled={laudos.pagina === 0 || laudos.carregando}
                      >
                        Anterior
                      </Button>
                      <Button
                        size="sm"
                        variant="outline"
                        className="h-6 text-[11px]"
                        onClick={laudos.proximaPagina}
                        disabled={laudos.pagina >= laudos.totalPaginas - 1 || laudos.carregando}
                      >
                        Próxima
                      </Button>
                    </div>
                  )}
                </div>
              )}
            </div>

            <div className="space-y-1">
              <label className="text-[11px] font-bold uppercase text-red-800">2. Motivo da condenação *</label>
              <Textarea
                value={motivo}
                onChange={(e) => setMotivo(e.target.value)}
                placeholder="Ex.: carcaça trincada, engrenagem quebrada, cilindro sem recuperação..."
                className="bg-white min-h-[80px] text-sm"
              />
              {!motivoValido && motivo.length > 0 && (
                <p className="text-[11px] text-red-600">Mínimo de {MIN_MOTIVO_CONDENACAO} caracteres.</p>
              )}
            </div>
          </div>

          <DialogFooter className="gap-2">
            <Button variant="outline" onClick={() => setAberto(false)} disabled={ocupado}>
              Voltar
            </Button>
            <Button
              onClick={() => condenar.mutate({ itemId: item.id, motivo }, { onSuccess: () => setAberto(false) })}
              disabled={ocupado || !motivoValido || !temLaudo}
              title={!temLaudo ? "Anexe ao menos uma foto do laudo" : undefined}
              className="bg-red-600 hover:bg-red-700 text-white gap-2"
            >
              {condenar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <ShieldX className="w-4 h-4" />}
              Condenar item
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}
