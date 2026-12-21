import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { AlertTriangle, FileCheck2, Info, Loader2, Mail, RotateCcw, Send } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Checkbox } from "@/shared/components/ui/checkbox";
import { Input } from "@/shared/components/ui/input";
import { Switch } from "@/shared/components/ui/switch";
import { Textarea } from "@/shared/components/ui/textarea";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/shared/components/ui/dialog";
import { formatarDataHora } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { normalizarEmail } from "@/shared/lib/email";
import {
  MIN_MOTIVO_REENVIO,
  formatarNumeroOsr,
  prepararNotificacaoOsr,
  ultimaNotificacaoOsr,
  type OsrOrdemDetalhe,
  type OsrPreparoNotificacao,
} from "@/entities/osr";
import {
  MAX_ASSUNTO_NOTIFICACAO,
  MAX_TEXTO_NOTIFICACAO,
  alternarComprovante,
  chaveNotificacoes,
  edicaoDoTexto,
  emailDiferenteDoCrm,
  formInicial,
  seloEnvio,
  textoPadrao,
  validarNotificacao,
  type FormNotificacao,
} from "../model/notificacao";
import { useNotificarCliente } from "../model/useNotificarCliente";
import { HistoricoNotificacoes } from "./HistoricoNotificacoes";
import { SeloEnvio } from "./SeloEnvio";

/** Linha "Cliente" do cabeçalho da OSR concluída: último envio de e-mail e botão para notificar. */
export function NotificarClienteOrdem({ ordem }: { ordem: OsrOrdemDetalhe }) {
  const [aberto, setAberto] = useState(false);
  const visivel = ordem.status === "Concluída" && !!ordem.cliente_id;

  const { data: ultima, isLoading } = useQuery({
    queryKey: [...chaveNotificacoes(ordem.id), "ultima"],
    queryFn: () => ultimaNotificacaoOsr(ordem.id),
    enabled: visivel,
  });

  if (!visivel) return null;

  return (
    <div className="flex flex-wrap items-center gap-2 min-w-0">
      <Mail className="w-4 h-4 text-slate-400 shrink-0" />
      {isLoading ? (
        <Loader2 className="w-3.5 h-3.5 animate-spin text-slate-400" />
      ) : ultima ? (
        <span className="min-w-0 flex flex-wrap items-center gap-x-2 gap-y-0.5">
          <SeloEnvio {...seloEnvio(ultima)} />
          <span className="break-all">{ultima.email_destinatario}</span>
          <span className="text-slate-500">{formatarDataHora(ultima.enviado_em ?? ultima.criado_em)}</span>
        </span>
      ) : (
        <span className="text-slate-500">Cliente ainda não notificado</span>
      )}
      <Button
        size="sm"
        variant="ghost"
        onClick={() => setAberto(true)}
        className="h-7 text-[11px] gap-1 text-indigo-700 hover:bg-indigo-50"
      >
        <Send className="w-3 h-3" /> {ultima?.status_envio === "ENVIADO" ? "Reenviar / histórico" : "Notificar cliente"}
      </Button>
      {/* Montado só aberto: a prévia é lida de novo a cada abertura */}
      {aberto && <NotificarDialog ordem={ordem} onFechar={() => setAberto(false)} />}
    </div>
  );
}

function NotificarDialog({ ordem, onFechar }: { ordem: OsrOrdemDetalhe; onFechar: () => void }) {
  const notificar = useNotificarCliente(ordem.id);
  const { data: preparo, isLoading, error } = useQuery({
    queryKey: [...chaveNotificacoes(ordem.id), "preparo"],
    queryFn: () => prepararNotificacaoOsr(ordem.id),
    staleTime: 0,
  });

  return (
    <Dialog open onOpenChange={(v) => !v && !notificar.isPending && onFechar()}>
      <DialogContent className="max-w-[calc(100vw-1rem)] sm:max-w-2xl max-h-[90vh] overflow-y-auto p-4">
        <DialogHeader>
          <DialogTitle>Notificar cliente por e-mail</DialogTitle>
          <DialogDescription>
            {formatarNumeroOsr(ordem.numero_osr)} · {ordem.cliente?.nome_fantasia || ordem.cliente?.razao_social}. O e-mail
            informa a conclusão, os itens entregues e os descartados, sem nenhum valor.
          </DialogDescription>
        </DialogHeader>

        {isLoading ? (
          <p className="py-8 text-center text-sm text-slate-500 flex items-center justify-center gap-2">
            <Loader2 className="w-4 h-4 animate-spin" /> Preparando a prévia...
          </p>
        ) : error || !preparo ? (
          <p role="alert" className="text-sm text-red-700 bg-red-50 border border-red-200 rounded p-3">
            Não foi possível preparar a notificação: {mensagemErro(error)}
          </p>
        ) : (
          // key: o formulário nasce da prévia carregada (e-mail do CRM, comprovante)
          <FormularioEnvio key={preparo.ordem.id} preparo={preparo} notificar={notificar} onFechar={onFechar} />
        )}

        <HistoricoNotificacoes ordemId={ordem.id} />
      </DialogContent>
    </Dialog>
  );
}

function FormularioEnvio({
  preparo,
  notificar,
  onFechar,
}: {
  preparo: OsrPreparoNotificacao;
  notificar: ReturnType<typeof useNotificarCliente>;
  onFechar: () => void;
}) {
  const [form, setForm] = useState<FormNotificacao>(() => formInicial(preparo));
  const [tentou, setTentou] = useState(false);
  const alterar = (patch: Partial<FormNotificacao>) => setForm((f) => ({ ...f, ...patch }));

  const erro = validarNotificacao(preparo, form);
  const diferenteCrm = emailDiferenteDoCrm(preparo, form.email);
  const edicao = edicaoDoTexto(preparo, form);
  // Corpo editado: ligar/desligar o comprovante não reescreve o texto
  const corpoEditado = edicao.texto !== null;
  const emailCrm = preparo.cliente?.email_crm;

  const enviar = () => {
    setTentou(true);
    if (erro) return;
    notificar.mutate(
      {
        email: normalizarEmail(form.email),
        incluirComprovante: form.incluirComprovante,
        reenvioMotivo: preparo.exige_motivo ? form.motivo.trim() : null,
        atualizarCrm: diferenteCrm && form.atualizarCrm,
        // Só a edição vai ao servidor; sem edição, vale o modelo renderizado lá
        assunto: edicao.assunto,
        texto: edicao.texto,
      },
      { onSuccess: onFechar },
    );
  };

  return (
    <div className="space-y-3">
      {preparo.bloqueio && (
        <p role="status" className="text-xs text-amber-800 bg-amber-50 border border-amber-200 rounded p-2 flex gap-2">
          <AlertTriangle className="w-4 h-4 shrink-0" /> {preparo.bloqueio}
        </p>
      )}

      <div className="space-y-1">
        <label htmlFor="osr-notificar-email" className="text-[11px] font-bold text-slate-600">
          E-mail do cliente
        </label>
        <Input
          id="osr-notificar-email"
          type="email"
          inputMode="email"
          autoComplete="off"
          value={form.email}
          onChange={(e) => alterar({ email: e.target.value })}
          placeholder="cliente@empresa.com.br"
          maxLength={254}
          className="h-9 text-sm"
        />
        <p className="text-[11px] text-slate-500 break-all">
          {emailCrm ? <>No cadastro do cliente: {emailCrm}</> : "Sem e-mail no cadastro do cliente."}
        </p>
        {diferenteCrm && (
          <label className="flex items-center gap-2 text-xs text-slate-700 cursor-pointer">
            <Checkbox checked={form.atualizarCrm} onCheckedChange={(v) => alterar({ atualizarCrm: v === true })} />
            Salvar este e-mail no cadastro do cliente
          </label>
        )}
      </div>

      <div className="rounded-lg border p-2.5 flex items-start justify-between gap-3">
        <div className="min-w-0 text-xs">
          <p className="font-bold text-slate-700 flex items-center gap-1.5">
            <FileCheck2 className="w-3.5 h-3.5 text-violet-600" /> Incluir comprovante de entrega
          </p>
          <p className="text-slate-500">
            {preparo.comprovante.disponivel
              ? `Gerado em ${formatarDataHora(preparo.comprovante.gerado_em)}. O link no e-mail vale por 7 dias.`
              : "Gere o Comprovante de entrega na seção de PDFs para incluí-lo."}
          </p>
        </div>
        <Switch
          checked={form.incluirComprovante}
          disabled={!preparo.comprovante.disponivel}
          onCheckedChange={(v) => setForm((f) => alternarComprovante(preparo, f, v))}
          aria-label="Incluir comprovante de entrega"
        />
      </div>

      {preparo.exige_motivo && (
        <div className="space-y-1">
          <label htmlFor="osr-notificar-motivo" className="text-[11px] font-bold text-slate-600">
            Motivo do reenvio
          </label>
          <p className="text-[11px] text-slate-500">
            O cliente já foi notificado em {formatarDataHora(preparo.ultimo_enviado_em)}.
          </p>
          <Textarea
            id="osr-notificar-motivo"
            value={form.motivo}
            onChange={(e) => alterar({ motivo: e.target.value })}
            rows={2}
            maxLength={500}
            placeholder={`Ex.: cliente pediu novo envio (mínimo de ${MIN_MOTIVO_REENVIO} caracteres)`}
            className="text-sm"
          />
        </div>
      )}

      <div className="space-y-2">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <p className="text-[11px] font-bold text-slate-600">
            Prévia do e-mail <span className="font-normal text-slate-500">(pode ser ajustada antes de enviar)</span>
          </p>
          {edicao.editado && (
            <Button
              type="button"
              size="sm"
              variant="ghost"
              onClick={() => alterar({ assunto: preparo.assunto, texto: textoPadrao(preparo, form.incluirComprovante) })}
              className="h-7 text-[11px] gap-1 text-slate-600"
            >
              <RotateCcw className="w-3 h-3" /> Restaurar texto
            </Button>
          )}
        </div>
        <p className="text-[11px] text-slate-500 flex items-center gap-1">
          <Info className="w-3 h-3 shrink-0" />
          {preparo.template_personalizado
            ? "Texto do modelo da empresa (Configurações > Gatilhos e Webhooks)."
            : "Texto padrão do sistema; um administrador pode personalizar o modelo em Configurações > Gatilhos e Webhooks."}
        </p>
        <p className="text-xs text-slate-600">
          <span className="text-slate-500">Para:</span>{" "}
          <span className="break-all">{normalizarEmail(form.email) || "—"}</span>
        </p>
        <div className="space-y-1">
          <label htmlFor="osr-notificar-assunto" className="text-[11px] font-bold text-slate-600">
            Assunto
          </label>
          <Input
            id="osr-notificar-assunto"
            value={form.assunto}
            onChange={(e) => alterar({ assunto: e.target.value.replace(/[\r\n]+/g, " ") })}
            maxLength={MAX_ASSUNTO_NOTIFICACAO}
            className="h-9 text-sm"
          />
        </div>
        <div className="space-y-1">
          <label htmlFor="osr-notificar-texto" className="text-[11px] font-bold text-slate-600">
            Texto
          </label>
          <Textarea
            id="osr-notificar-texto"
            value={form.texto}
            onChange={(e) => alterar({ texto: e.target.value })}
            rows={12}
            maxLength={MAX_TEXTO_NOTIFICACAO}
            className="text-sm leading-relaxed"
          />
          {corpoEditado && (
            <p className="text-[11px] text-amber-700">
              Texto editado: ao incluir ou retirar o comprovante, ajuste a linha do comprovante manualmente.
            </p>
          )}
        </div>
      </div>

      {tentou && erro && (
        <p role="alert" className="text-xs text-red-700 bg-red-50 border border-red-200 rounded p-2">
          {erro}
        </p>
      )}

      <DialogFooter className="gap-2">
        <Button variant="outline" onClick={onFechar} disabled={notificar.isPending}>
          Fechar
        </Button>
        <Button onClick={enviar} disabled={notificar.isPending || !preparo.pode_enviar} className="gap-2">
          {notificar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
          {preparo.exige_motivo ? "Reenviar e-mail" : "Enviar e-mail"}
        </Button>
      </DialogFooter>
    </div>
  );
}
