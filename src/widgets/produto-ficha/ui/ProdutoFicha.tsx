import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { AlertCircle, ArrowLeft, Loader2, Save } from "lucide-react";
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
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/shared/components/ui/tabs";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { carregarFichaProduto, rotuloTipoItem, type ProdutoFicha as Ficha } from "@/entities/produto";
import { AvaliacoesProduto } from "@/features/produto-avaliar";
import {
  AbaCodigosCompatibilidade,
  AbaFiscal,
  AbaGeral,
  AbaMaquina,
  AbaMidia,
  useProdutoFormulario,
  type AbaFormulario,
} from "@/features/produto-editar";
import { NotasIdentificacao } from "@/features/produto-identificacao";

type Aba = AbaFormulario | "midia" | "resenhas" | "identificacao";

const ROTULOS: Record<Aba, string> = {
  geral: "Geral & classificação",
  codigos: "Códigos & compatibilidade",
  maquina: "Máquina",
  fiscal: "Fiscal",
  midia: "Mídia",
  resenhas: "Resenhas",
  identificacao: "Identificação",
};

interface Props {
  /** null = novo produto. */
  produtoId: string | null;
  onVoltar: () => void;
  /** Produto novo gravado: a ficha passa a editar este id. */
  onCriado: (id: string) => void;
}

/** Ficha do produto em abas: cadastro (uma transação), mídia, resenhas e notas. */
export function ProdutoFicha({ produtoId, onVoltar, onCriado }: Props) {
  const [aba, setAba] = useState<Aba>("geral");
  // Só muda depois de salvar: refetch em segundo plano não descarta o que está sendo editado.
  const [versao, setVersao] = useState(0);
  const ficha = useQuery({
    queryKey: ["produtos", "ficha", produtoId],
    queryFn: () => carregarFichaProduto(produtoId!),
    enabled: !!produtoId,
  });

  if (produtoId && ficha.isLoading) {
    return (
      <div className="p-16 flex justify-center">
        <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
      </div>
    );
  }
  if (produtoId && ficha.isError) {
    return (
      <div className="p-8 space-y-3 text-center">
        <p className="text-red-700">{mensagemErro(ficha.error)}</p>
        <Button variant="outline" onClick={onVoltar}>
          <ArrowLeft className="w-4 h-4 mr-2" /> Voltar ao catálogo
        </Button>
      </div>
    );
  }

  return (
    <FichaConteudo
      // Remonta com o estado do servidor depois de salvar
      key={`${produtoId ?? "novo"}-${versao}`}
      ficha={produtoId ? (ficha.data ?? null) : null}
      aba={aba}
      onAba={setAba}
      onVoltar={onVoltar}
      onCriado={onCriado}
      onSalvo={async () => {
        await ficha.refetch();
        setVersao((v) => v + 1);
      }}
    />
  );
}

interface ConteudoProps {
  ficha: Ficha | null;
  aba: Aba;
  onAba: (a: Aba) => void;
  onVoltar: () => void;
  onCriado: (id: string) => void;
  onSalvo: () => Promise<void>;
}

function FichaConteudo({ ficha, aba, onAba, onVoltar, onCriado, onSalvo }: ConteudoProps) {
  const estado = useProdutoFormulario(ficha);
  const [confirmarSaida, setConfirmarSaida] = useState(false);
  const [mostrarErros, setMostrarErros] = useState(false);
  const ehMaquina = estado.form.tipo_item === "MAQUINA";
  const abas: Aba[] = ["geral", "codigos", ...(ehMaquina ? (["maquina"] as Aba[]) : []), "fiscal", "midia", "resenhas", "identificacao"];
  const abaAtual: Aba = abas.includes(aba) ? aba : "geral";
  const errosPorAba = (a: Aba) => estado.erros.filter((e) => e.aba === a).length;

  const salvar = () => {
    if (estado.erros.length > 0) {
      setMostrarErros(true);
      onAba(estado.erros[0].aba);
      return;
    }
    estado.salvar.mutate(undefined, {
      onSuccess: (r) => {
        toast({ title: r.criado ? "Produto cadastrado" : "Produto atualizado", description: estado.form.nome.trim() });
        if (r.avisoImagem)
          toast({ title: "Imagem não enviada", description: `O produto foi salvo, mas a imagem falhou: ${r.avisoImagem}`, variant: "destructive" });
        if (r.criado) onCriado(r.id);
        else void onSalvo();
      },
      onError: (e) => toast({ title: "Não foi possível salvar", description: mensagemErro(e), variant: "destructive" }),
    });
  };

  const voltar = () => (estado.alterado ? setConfirmarSaida(true) : onVoltar());

  return (
    <div className="space-y-4">
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
        <div className="flex items-center gap-3 min-w-0">
          <Button variant="ghost" size="sm" onClick={voltar} aria-label="Voltar ao catálogo">
            <ArrowLeft className="w-5 h-5" />
          </Button>
          <div className="min-w-0">
            <h1 className="text-xl font-black text-slate-800 truncate">{ficha ? ficha.nome : "Novo produto"}</h1>
            <p className="text-xs text-slate-500 truncate">
              {ficha ? [ficha.sku, rotuloTipoItem(ficha.tipo_item), ficha.ativo ? null : "Inativo"].filter(Boolean).join(" · ") : "Preencha os dados e salve; resenhas e notas ficam disponíveis depois."}
            </p>
          </div>
        </div>
        <div className="flex items-center gap-2">
          {estado.alterado && <span className="text-xs text-amber-700 font-medium">Alterações não salvas</span>}
          <Button onClick={salvar} disabled={estado.salvar.isPending || (!!ficha && !estado.alterado)} className="gap-2">
            {estado.salvar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
            {ficha ? "Salvar alterações" : "Cadastrar produto"}
          </Button>
        </div>
      </div>

      {mostrarErros && estado.erros.length > 0 && (
        <div className="rounded-lg border border-red-200 bg-red-50 p-3 text-sm text-red-800 space-y-1" role="alert">
          <p className="font-semibold flex items-center gap-2">
            <AlertCircle className="w-4 h-4" /> Corrija antes de salvar:
          </p>
          <ul className="list-disc pl-6 space-y-0.5">
            {estado.erros.map((e, i) => (
              <li key={i}>
                <button type="button" className="underline-offset-2 hover:underline text-left" onClick={() => onAba(e.aba)}>
                  {ROTULOS[e.aba]}: {e.mensagem}
                </button>
              </li>
            ))}
          </ul>
        </div>
      )}

      <Tabs value={abaAtual} onValueChange={(v) => onAba(v as Aba)}>
        <TabsList className="flex h-auto flex-wrap justify-start gap-1 bg-slate-100 p-1">
          {abas.map((a) => {
            const semProduto = !ficha && (a === "resenhas" || a === "identificacao");
            const n = mostrarErros ? errosPorAba(a) : 0;
            return (
              <TabsTrigger key={a} value={a} disabled={semProduto} title={semProduto ? "Disponível depois de cadastrar o produto" : undefined}>
                {ROTULOS[a]}
                {n > 0 && <span className="ml-1.5 rounded-full bg-red-600 text-white text-[10px] font-bold px-1.5">{n}</span>}
              </TabsTrigger>
            );
          })}
        </TabsList>

        <div className="mt-4 rounded-xl border border-slate-200 bg-white p-4 sm:p-6">
          <TabsContent value="geral" className="mt-0">
            <AbaGeral estado={estado} ficha={ficha} />
          </TabsContent>
          <TabsContent value="codigos" className="mt-0">
            <AbaCodigosCompatibilidade estado={estado} ficha={ficha} />
          </TabsContent>
          {ehMaquina && (
            <TabsContent value="maquina" className="mt-0">
              <AbaMaquina estado={estado} />
            </TabsContent>
          )}
          <TabsContent value="fiscal" className="mt-0">
            <AbaFiscal estado={estado} />
          </TabsContent>
          <TabsContent value="midia" className="mt-0">
            <AbaMidia estado={estado} ficha={ficha} />
          </TabsContent>
          {ficha && (
            <>
              <TabsContent value="resenhas" className="mt-0">
                <AvaliacoesProduto produtoId={ficha.id} fabricante={ficha.marca?.nome} />
              </TabsContent>
              <TabsContent value="identificacao" className="mt-0">
                <NotasIdentificacao produto={ficha} />
              </TabsContent>
            </>
          )}
        </div>
      </Tabs>

      <AlertDialog open={confirmarSaida} onOpenChange={setConfirmarSaida}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Descartar alterações?</AlertDialogTitle>
            <AlertDialogDescription>Há alterações não salvas na ficha. Ao voltar, elas serão perdidas.</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>Continuar editando</AlertDialogCancel>
            <AlertDialogAction onClick={onVoltar} className="bg-red-600 hover:bg-red-700">
              Descartar e voltar
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
