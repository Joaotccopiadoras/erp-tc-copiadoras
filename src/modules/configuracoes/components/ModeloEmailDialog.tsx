import { useRef, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { AlertTriangle, Braces, Loader2, Mail, RotateCcw, Save } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/shared/components/ui/dialog";
import { toast } from "@/shared/hooks/use-toast";
import { formatarDataHora } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  buscarModeloEmail,
  buscarModeloEmailPadrao,
  removerModeloEmail,
  salvarModeloEmail,
  type ModeloEmail,
  type TextoEmailPadrao,
} from "../api/emailTemplates";
import type { EventoWebhook, VariavelEmail } from "../model/eventosWebhook";
import { MAX_ASSUNTO_EMAIL, MAX_CORPO_EMAIL, validarModeloEmail, variaveisDesconhecidas } from "../model/modeloEmail";

interface Props {
  evento: EventoWebhook & { email: { variaveis: readonly VariavelEmail[] } };
  onFechar: () => void;
}

const chaveModelo = (evento: string) => ["configuracoes", "modelo-email", evento] as const;

/** Modelo de e-mail (assunto e corpo com variáveis) de um evento de automação, por empresa. */
export function ModeloEmailDialog({ evento, onFechar }: Props) {
  const { data, isLoading, error } = useQuery({
    queryKey: chaveModelo(evento.valor),
    queryFn: async () => {
      const [modelo, padrao] = await Promise.all([buscarModeloEmail(evento.valor), buscarModeloEmailPadrao(evento.valor)]);
      return { modelo, padrao };
    },
    staleTime: 0,
  });

  return (
    <Dialog open onOpenChange={(v) => !v && onFechar()}>
      <DialogContent className="max-w-[calc(100vw-1rem)] sm:max-w-3xl max-h-[90vh] overflow-y-auto p-4">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <Mail className="w-5 h-5 text-orange-600" /> Modelo de e-mail
          </DialogTitle>
          <DialogDescription>
            {evento.rotulo}. O texto vale para toda a empresa; quem envia ainda pode ajustar a prévia antes de mandar.
          </DialogDescription>
        </DialogHeader>

        {isLoading ? (
          <p className="py-8 text-center text-sm text-slate-500 flex items-center justify-center gap-2">
            <Loader2 className="w-4 h-4 animate-spin" /> Carregando o modelo...
          </p>
        ) : error || !data?.padrao ? (
          <p role="alert" className="text-sm text-red-700 bg-red-50 border border-red-200 rounded p-3">
            {error ? `Não foi possível carregar o modelo: ${mensagemErro(error)}` : "Este evento não tem modelo de e-mail."}
          </p>
        ) : (
          <FormularioModelo evento={evento} modelo={data.modelo} padrao={data.padrao} onFechar={onFechar} />
        )}
      </DialogContent>
    </Dialog>
  );
}

function FormularioModelo({
  evento,
  modelo,
  padrao,
  onFechar,
}: Props & { modelo: ModeloEmail | null; padrao: TextoEmailPadrao }) {
  const qc = useQueryClient();
  const [assunto, setAssunto] = useState(modelo?.assunto_template ?? padrao.assunto);
  const [corpo, setCorpo] = useState(modelo?.corpo_template ?? padrao.corpo);
  const [tentou, setTentou] = useState(false);
  const refAssunto = useRef<HTMLInputElement>(null);
  const refCorpo = useRef<HTMLTextAreaElement>(null);
  // Campo que recebe a variável clicada (o último em foco; corpo por padrão)
  const campoAtivo = useRef<"assunto" | "corpo">("corpo");

  const variaveis = evento.email.variaveis;
  const erro = validarModeloEmail(assunto, corpo);
  const desconhecidas = variaveisDesconhecidas(`${assunto}\n${corpo}`, variaveis);
  const igualPadrao = assunto === padrao.assunto && corpo === padrao.corpo;

  const salvar = useMutation({
    // Igual ao padrão: apaga o modelo da empresa (mudanças futuras do padrão passam a valer)
    mutationFn: () => (igualPadrao ? removerModeloEmail(evento.valor) : salvarModeloEmail(evento.valor, assunto, corpo)),
    onSuccess: () => {
      toast({
        title: igualPadrao ? "Texto padrão restaurado" : "Modelo de e-mail salvo",
        description: evento.rotulo,
      });
      qc.invalidateQueries({ queryKey: chaveModelo(evento.valor) });
      onFechar();
    },
    onError: (e) => toast({ title: "Não foi possível salvar o modelo", description: mensagemErro(e), variant: "destructive" }),
  });

  const inserirVariavel = (chave: string) => {
    const marcacao = `{{${chave}}}`;
    const noAssunto = campoAtivo.current === "assunto";
    const el = noAssunto ? refAssunto.current : refCorpo.current;
    const atual = noAssunto ? assunto : corpo;
    const inicio = el?.selectionStart ?? atual.length;
    const fim = el?.selectionEnd ?? atual.length;
    const novo = atual.slice(0, inicio) + marcacao + atual.slice(fim);
    if (noAssunto) setAssunto(novo);
    else setCorpo(novo);
    requestAnimationFrame(() => {
      el?.focus();
      el?.setSelectionRange(inicio + marcacao.length, inicio + marcacao.length);
    });
  };

  const confirmar = () => {
    setTentou(true);
    if (erro) return;
    salvar.mutate();
  };

  return (
    <div className="space-y-3">
      <p className="text-[11px] text-slate-500">
        {modelo
          ? `Modelo personalizado · atualizado em ${formatarDataHora(modelo.atualizado_em)}${modelo.atualizado_por ? ` por ${modelo.atualizado_por}` : ""}.`
          : "Usando o texto padrão do sistema."}
      </p>

      <div className="space-y-1.5">
        <p className="text-[11px] font-bold text-slate-600 flex items-center gap-1">
          <Braces className="w-3.5 h-3.5" /> Variáveis (clique para inserir no campo em foco)
        </p>
        <div className="flex flex-wrap gap-1.5">
          {variaveis.map((v) => (
            <button
              key={v.chave}
              type="button"
              title={v.descricao}
              // mousedown: mantém o foco e a seleção do campo
              onMouseDown={(e) => e.preventDefault()}
              onClick={() => inserirVariavel(v.chave)}
              className="font-mono text-[11px] px-2 py-0.5 rounded-full border border-orange-200 bg-orange-50 text-orange-800 hover:bg-orange-100"
            >
              {`{{${v.chave}}}`}
            </button>
          ))}
        </div>
        <ul className="text-[11px] text-slate-500 grid gap-x-4 sm:grid-cols-2">
          {variaveis.map((v) => (
            <li key={v.chave} className="min-w-0">
              <span className="font-mono text-slate-600">{v.chave}</span>: {v.descricao}
            </li>
          ))}
        </ul>
      </div>

      <div className="space-y-1">
        <label htmlFor="modelo-email-assunto" className="text-[11px] font-bold text-slate-600">
          Assunto
        </label>
        <Input
          id="modelo-email-assunto"
          ref={refAssunto}
          value={assunto}
          onFocus={() => (campoAtivo.current = "assunto")}
          onChange={(e) => setAssunto(e.target.value.replace(/[\r\n]+/g, " "))}
          maxLength={MAX_ASSUNTO_EMAIL}
          className="h-9 text-sm"
        />
      </div>

      <div className="space-y-1">
        <label htmlFor="modelo-email-corpo" className="text-[11px] font-bold text-slate-600">
          Corpo do e-mail
        </label>
        <Textarea
          id="modelo-email-corpo"
          ref={refCorpo}
          value={corpo}
          onFocus={() => (campoAtivo.current = "corpo")}
          onChange={(e) => setCorpo(e.target.value)}
          rows={14}
          maxLength={MAX_CORPO_EMAIL}
          className="text-sm font-mono leading-relaxed"
        />
        <p className="text-[11px] text-slate-400 text-right">
          {corpo.length.toLocaleString("pt-BR")} / {MAX_CORPO_EMAIL.toLocaleString("pt-BR")}
        </p>
      </div>

      {desconhecidas.length > 0 && (
        <p role="status" className="text-xs text-amber-800 bg-amber-50 border border-amber-200 rounded p-2 flex gap-2">
          <AlertTriangle className="w-4 h-4 shrink-0" />
          <span>
            Variáveis não reconhecidas (vão aparecer no e-mail como estão):{" "}
            <span className="font-mono">{desconhecidas.map((c) => `{{${c}}}`).join(", ")}</span>
          </span>
        </p>
      )}

      {tentou && erro && (
        <p role="alert" className="text-xs text-red-700 bg-red-50 border border-red-200 rounded p-2">
          {erro}
        </p>
      )}

      <DialogFooter className="flex-col-reverse sm:flex-row sm:items-center sm:justify-between gap-2">
        <Button
          variant="ghost"
          onClick={() => {
            setAssunto(padrao.assunto);
            setCorpo(padrao.corpo);
          }}
          disabled={salvar.isPending || igualPadrao}
          title="Preenche com o texto padrão; salve para confirmar"
          className="gap-1.5 text-slate-600"
        >
          <RotateCcw className="w-4 h-4" /> Restaurar padrão
        </Button>
        <div className="flex gap-2 justify-end">
          <Button variant="outline" onClick={onFechar} disabled={salvar.isPending}>
            Cancelar
          </Button>
          <Button onClick={confirmar} disabled={salvar.isPending} className="gap-2 bg-orange-600 hover:bg-orange-700 text-white">
            {salvar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
            Salvar
          </Button>
        </div>
      </DialogFooter>
    </div>
  );
}
