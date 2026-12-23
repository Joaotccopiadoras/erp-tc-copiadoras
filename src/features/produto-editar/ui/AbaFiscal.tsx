import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { AlertTriangle, FileDigit, Loader2, Plus, Sparkles, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { toast } from "@/shared/hooks/use-toast";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { buscarNcmPorCodigo, formatarNcm, NcmSearchModal, type Ncm } from "@/entities/ncm";
import { ORIGENS_MERCADORIA } from "@/entities/produto";
import { sugerirFiscalPorIA } from "../api/sugerirFiscal";
import type { ProdutoFormularioState } from "../model/useProdutoFormulario";
import { Campo } from "./Campo";

const NENHUM = "__nenhum__";

/** Dados fiscais (log_produtos_fiscal). NCM pelo catálogo da empresa; tudo vazio = sem registro fiscal. */
export function AbaFiscal({ estado }: { estado: ProdutoFormularioState }) {
  const { form, setFiscal } = estado;
  const f = form.fiscal;
  const [sugerindo, setSugerindo] = useState(false);
  // null = fechado; "" = abrir na lista; código = abrir no cadastro com o código
  const [modalNcm, setModalNcm] = useState<string | null>(null);
  const ncm = f.ncm.replace(/\D/g, "");

  const noCatalogo = useQuery({
    queryKey: ["ncms", "codigo", ncm],
    queryFn: () => buscarNcmPorCodigo(ncm),
    enabled: ncm.length === 8,
    staleTime: 60_000,
  });

  const escolher = (n: Ncm) => {
    const cestVazio = f.cest.replace(/\D/g, "") === "";
    setFiscal({ ncm: n.codigo, ...(cestVazio && n.cest_padrao ? { cest: n.cest_padrao } : {}) });
    if (cestVazio && n.cest_padrao) toast({ title: "CEST preenchido", description: `CEST padrão do NCM: ${n.cest_padrao}.` });
  };

  const sugerir = async () => {
    if (!form.nome.trim()) {
      toast({ title: "Informe o nome do produto", description: "A sugestão usa o nome e a categoria.", variant: "destructive" });
      return;
    }
    setSugerindo(true);
    try {
      const s = await sugerirFiscalPorIA(form.nome.trim(), form.categoria?.nome ?? null);
      setFiscal({ ncm: s.ncm || f.ncm, cest: s.cest || f.cest });
      toast({ title: "Sugestão aplicada", description: "Confira NCM e CEST antes de salvar." });
    } catch (e) {
      toast({ title: "Não foi possível sugerir", description: mensagemErro(e), variant: "destructive" });
    } finally {
      setSugerindo(false);
    }
  };

  const foraDoCatalogo = ncm.length === 8 && noCatalogo.isSuccess && noCatalogo.data === null;
  const inativo = noCatalogo.data?.ativo === false;

  return (
    <div className="space-y-4">
      <div className="flex justify-end">
        <Button type="button" variant="outline" size="sm" onClick={sugerir} disabled={sugerindo} className="gap-2">
          {sugerindo ? <Loader2 className="w-4 h-4 animate-spin" /> : <Sparkles className="w-4 h-4 text-indigo-600" />}
          Sugerir NCM/CEST com IA
        </Button>
      </div>
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        <Campo rotulo="NCM" className="sm:col-span-2" dica="Escolha no catálogo da empresa (busca por código ou grupo).">
          <div className="flex gap-1">
            <Button
              type="button"
              variant="outline"
              onClick={() => setModalNcm("")}
              className={`flex-1 min-w-0 justify-start bg-white ${ncm ? "text-slate-800" : "text-slate-400 font-normal"}`}
            >
              <FileDigit className="w-4 h-4 mr-2 shrink-0" />
              <span className="truncate">
                {ncm ? (
                  <>
                    <span className="font-mono font-semibold">{formatarNcm(ncm)}</span>
                    {noCatalogo.data && <span className="text-slate-500"> · {noCatalogo.data.grupo}</span>}
                  </>
                ) : (
                  "Escolher NCM..."
                )}
              </span>
              {noCatalogo.isFetching && <Loader2 className="w-3.5 h-3.5 ml-auto animate-spin text-slate-400 shrink-0" />}
            </Button>
            {ncm && (
              <Button type="button" variant="ghost" className="px-2" onClick={() => setFiscal({ ncm: "" })} aria-label="Limpar NCM">
                <X className="w-4 h-4" />
              </Button>
            )}
          </div>
          {foraDoCatalogo && (
            <div className="flex flex-wrap items-center gap-2 text-xs text-amber-800 bg-amber-50 border border-amber-200 rounded-md px-2 py-1.5">
              <AlertTriangle className="w-3.5 h-3.5 shrink-0" /> Este NCM ainda não está no catálogo.
              <Button type="button" variant="outline" size="sm" className="h-7 gap-1 bg-white" onClick={() => setModalNcm(ncm)}>
                <Plus className="w-3.5 h-3.5" /> Salvar no catálogo
              </Button>
            </div>
          )}
          {ncm.length > 0 && ncm.length !== 8 && <p className="text-xs text-red-700">NCM inválido: precisa de 8 dígitos. Escolha outro no catálogo.</p>}
          {inativo && <p className="text-xs text-amber-700">Este NCM está inativo no catálogo.</p>}
        </Campo>
        <Campo rotulo="CEST" htmlFor="f-cest" dica="7 dígitos (quando houver ST)">
          <Input id="f-cest" inputMode="numeric" maxLength={9} value={f.cest} onChange={(e) => setFiscal({ cest: e.target.value })} className="font-mono" />
        </Campo>
        <Campo rotulo="Origem da mercadoria">
          <Select value={f.origem_mercadoria || NENHUM} onValueChange={(v) => setFiscal({ origem_mercadoria: v === NENHUM ? "" : v })}>
            <SelectTrigger className="min-w-0 [&>span]:truncate">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value={NENHUM}>Não definida</SelectItem>
              {ORIGENS_MERCADORIA.map((o) => (
                <SelectItem key={o.valor} value={String(o.valor)}>
                  {o.rotulo}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </Campo>
        <Campo rotulo="Unidade tributável" htmlFor="f-utrib" dica="Ex.: UN, CX, KG">
          <Input id="f-utrib" maxLength={6} value={f.unidade_tributavel} onChange={(e) => setFiscal({ unidade_tributavel: e.target.value.toUpperCase() })} />
        </Campo>
        <Campo rotulo="Perfil tributário" htmlFor="f-perfil" dica="Regra fiscal usada na emissão (ex.: Revenda ST)">
          <Input id="f-perfil" maxLength={80} value={f.perfil_tributario} onChange={(e) => setFiscal({ perfil_tributario: e.target.value })} />
        </Campo>
      </div>

      {modalNcm !== null && (
        <NcmSearchModal
          isOpen
          codigoAtual={ncm || null}
          novoCodigo={modalNcm || null}
          onClose={() => setModalNcm(null)}
          onSelect={escolher}
        />
      )}
    </div>
  );
}
