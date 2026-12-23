import { useMemo, useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { Check, ChevronLeft, ChevronRight, FileDigit, Loader2, Pencil, Plus, Power, Search } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/shared/components/ui/dialog";
import { Input } from "@/shared/components/ui/input";
import { Label } from "@/shared/components/ui/label";
import { Switch } from "@/shared/components/ui/switch";
import { toast } from "@/shared/hooks/use-toast";
import { usePaginatedSearch } from "@/shared/hooks/usePaginatedSearch";
import { mensagemErro } from "@/shared/lib/supabase/db";
import { atualizarNcm, buscarNcms, criarNcm, definirNcmAtivo } from "../api/ncmApi";
import { formatarNcm, validarNcm, type Ncm, type NcmEntrada } from "../model/types";

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onSelect: (ncm: Ncm) => void;
  /** NCM do produto, destacado na lista. */
  codigoAtual?: string | null;
  /** Abre direto no cadastro com este código (ex.: sugerido pela IA). */
  novoCodigo?: string | null;
}

type Edicao = { modo: "novo" } | { modo: "editar"; ncm: Ncm };

const VAZIO: NcmEntrada = { codigo: "", grupo: "", descricao: null, cest_padrao: null };

/**
 * Catálogo de NCMs da empresa: busca paginada (15) por código ou grupo,
 * seleção e gestão (cadastrar, editar grupo/descrição/CEST padrão, inativar).
 */
export function NcmSearchModal({ isOpen, onClose, onSelect, codigoAtual, novoCodigo }: Props) {
  const qc = useQueryClient();
  const [inativos, setInativos] = useState(false);
  const [edicao, setEdicao] = useState<Edicao | null>(novoCodigo ? { modo: "novo" } : null);
  const [campos, setCampos] = useState<NcmEntrada>({ ...VAZIO, codigo: novoCodigo ?? "" });
  const [erro, setErro] = useState<string | null>(null);

  const fetcher = useMemo(() => buscarNcms(inativos), [inativos]);
  const busca = usePaginatedSearch<Ncm>({ queryKey: ["ncms", "busca", inativos], fetcher, enabled: isOpen });

  const invalidar = () => qc.invalidateQueries({ queryKey: ["ncms"] });

  const abrirNovo = () => {
    const t = busca.termo.replace(/\D/g, "");
    setCampos({ ...VAZIO, codigo: t.length === 8 ? t : "" });
    setErro(null);
    setEdicao({ modo: "novo" });
  };
  const abrirEdicao = (n: Ncm) => {
    setCampos({ codigo: n.codigo, grupo: n.grupo, descricao: n.descricao, cest_padrao: n.cest_padrao });
    setErro(null);
    setEdicao({ modo: "editar", ncm: n });
  };

  const salvar = useMutation({
    mutationFn: () => (edicao?.modo === "editar" ? atualizarNcm(edicao.ncm.id, campos) : criarNcm(campos)),
    onSuccess: (n) => {
      toast({ title: edicao?.modo === "editar" ? "NCM atualizado" : "NCM cadastrado", description: `${formatarNcm(n.codigo)} · ${n.grupo}` });
      setEdicao(null);
      invalidar();
    },
    onError: (e) => setErro(mensagemErro(e)),
  });

  const alternarAtivo = useMutation({
    mutationFn: (n: Ncm) => definirNcmAtivo(n.id, !n.ativo),
    onSuccess: (_, n) => {
      toast({ title: n.ativo ? "NCM inativado" : "NCM reativado", description: n.ativo ? "Produtos que já usam o código não mudam." : undefined });
      invalidar();
    },
    onError: (e) => toast({ title: "Não foi possível alterar", description: mensagemErro(e), variant: "destructive" }),
  });

  const fechar = () => {
    busca.limpar();
    setEdicao(null);
    setErro(null);
    onClose();
  };

  const tentarSalvar = () => {
    const normalizado = { ...campos, codigo: campos.codigo.replace(/\D/g, ""), cest_padrao: campos.cest_padrao?.replace(/\D/g, "") || null };
    const e = validarNcm(normalizado);
    if (e) {
      setErro(e);
      return;
    }
    salvar.mutate();
  };

  return (
    <Dialog open={isOpen} onOpenChange={(o) => !o && fechar()}>
      <DialogContent className="max-w-2xl grid-cols-[minmax(0,1fr)] w-[calc(100vw-2rem)] max-h-[90vh] overflow-y-auto overflow-x-hidden">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <FileDigit className="w-5 h-5 text-indigo-600" /> Catálogo de NCMs
          </DialogTitle>
          <DialogDescription>Busque pelo código ou pelo grupo (ex.: “Cartuchos de toner”, “Peças de fusor”).</DialogDescription>
        </DialogHeader>

        {edicao ? (
          <div className="space-y-4 min-w-0">
            <div className="grid gap-3 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
              <div className="space-y-1.5 min-w-0">
                <Label htmlFor="ncm-cod">Código NCM *</Label>
                <Input
                  id="ncm-cod"
                  inputMode="numeric"
                  maxLength={10}
                  value={campos.codigo}
                  disabled={edicao.modo === "editar"}
                  onChange={(e) => setCampos({ ...campos, codigo: e.target.value })}
                  placeholder="84433113"
                  className="font-mono"
                />
                {edicao.modo === "editar" && <p className="text-[11px] text-slate-500">O código não muda; cadastre outro NCM se precisar.</p>}
              </div>
              <div className="space-y-1.5 min-w-0">
                <Label htmlFor="ncm-cest">CEST padrão (opcional)</Label>
                <Input
                  id="ncm-cest"
                  inputMode="numeric"
                  maxLength={9}
                  value={campos.cest_padrao ?? ""}
                  onChange={(e) => setCampos({ ...campos, cest_padrao: e.target.value })}
                  placeholder="7 dígitos"
                  className="font-mono"
                />
              </div>
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="ncm-grupo">Grupo *</Label>
              <Input
                id="ncm-grupo"
                maxLength={120}
                value={campos.grupo}
                onChange={(e) => setCampos({ ...campos, grupo: e.target.value })}
                placeholder="Ex.: Cartuchos de toner"
              />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="ncm-desc">Descrição (opcional)</Label>
              <Input
                id="ncm-desc"
                maxLength={500}
                value={campos.descricao ?? ""}
                onChange={(e) => setCampos({ ...campos, descricao: e.target.value })}
                placeholder="Texto da TIPI ou observação interna"
              />
            </div>
            {erro && <p className="text-sm text-red-700">{erro}</p>}
            <div className="flex flex-col-reverse sm:flex-row sm:justify-end gap-2">
              <Button variant="outline" onClick={() => setEdicao(null)} disabled={salvar.isPending}>
                Voltar à lista
              </Button>
              <Button onClick={tentarSalvar} disabled={salvar.isPending}>
                {salvar.isPending && <Loader2 className="w-4 h-4 mr-2 animate-spin" />}
                {edicao.modo === "editar" ? "Salvar NCM" : "Cadastrar NCM"}
              </Button>
            </div>
          </div>
        ) : (
          <div className="space-y-3 min-w-0">
            <div className="flex flex-col sm:flex-row gap-2">
              <div className="relative flex-1 min-w-0">
                <Search className="w-4 h-4 absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400" />
                <Input
                  autoFocus
                  value={busca.termo}
                  onChange={(e) => busca.setTermo(e.target.value)}
                  placeholder="Código ou grupo"
                  className="pl-8"
                />
              </div>
              <Button variant="outline" onClick={abrirNovo} className="gap-1 shrink-0">
                <Plus className="w-4 h-4" /> Novo NCM
              </Button>
            </div>
            <label className="flex items-center gap-2 text-xs text-slate-600 cursor-pointer">
              <Switch checked={inativos} onCheckedChange={setInativos} /> Mostrar inativos
            </label>

            {busca.erro ? (
              <p className="text-sm text-red-700">{mensagemErro(busca.erro)}</p>
            ) : busca.carregando && busca.rows.length === 0 ? (
              <div className="py-8 flex justify-center">
                <Loader2 className="w-5 h-5 animate-spin text-slate-400" />
              </div>
            ) : busca.rows.length === 0 ? (
              <div className="py-6 text-center space-y-2">
                <p className="text-sm text-slate-500">Nenhum NCM encontrado.</p>
                <Button variant="outline" size="sm" onClick={abrirNovo} className="gap-1">
                  <Plus className="w-4 h-4" /> Cadastrar NCM
                </Button>
              </div>
            ) : (
              <ul className="divide-y divide-slate-100 rounded-lg border border-slate-200">
                {busca.rows.map((n) => {
                  const atual = n.codigo === codigoAtual;
                  return (
                    <li key={n.id} className={`flex items-center gap-2 p-2.5 ${atual ? "bg-indigo-50" : ""} ${n.ativo ? "" : "opacity-60"}`}>
                      <button
                        type="button"
                        disabled={!n.ativo}
                        onClick={() => {
                          onSelect(n);
                          fechar();
                        }}
                        className="flex-1 min-w-0 text-left rounded-md px-1 py-0.5 hover:bg-slate-50 disabled:cursor-not-allowed"
                        title={n.ativo ? "Usar este NCM" : "NCM inativo: reative para usar"}
                      >
                        <p className="font-mono font-bold text-slate-800 flex items-center gap-1.5">
                          {formatarNcm(n.codigo)}
                          {atual && <Check className="w-4 h-4 text-indigo-600" />}
                          {!n.ativo && <span className="font-sans text-[10px] uppercase text-slate-500 border rounded px-1">Inativo</span>}
                        </p>
                        <p className="text-sm text-slate-700 truncate">{n.grupo}</p>
                        <p className="text-[11px] text-slate-500 truncate">
                          {n.cest_padrao ? `CEST padrão ${n.cest_padrao}` : "Sem CEST padrão"}
                          {n.descricao ? ` · ${n.descricao}` : ""}
                        </p>
                      </button>
                      <Button variant="ghost" size="sm" className="h-8 px-2 shrink-0" onClick={() => abrirEdicao(n)} aria-label={`Editar NCM ${n.codigo}`}>
                        <Pencil className="w-4 h-4" />
                      </Button>
                      <Button
                        variant="ghost"
                        size="sm"
                        className={`h-8 px-2 shrink-0 ${n.ativo ? "text-red-600 hover:text-red-700" : "text-emerald-700"}`}
                        onClick={() => alternarAtivo.mutate(n)}
                        disabled={alternarAtivo.isPending}
                        aria-label={n.ativo ? `Inativar NCM ${n.codigo}` : `Reativar NCM ${n.codigo}`}
                        title={n.ativo ? "Inativar" : "Reativar"}
                      >
                        <Power className="w-4 h-4" />
                      </Button>
                    </li>
                  );
                })}
              </ul>
            )}

            <div className="flex items-center justify-between text-xs text-slate-500">
              <span>
                {busca.total} NCM(s) · Página {busca.pagina + 1} de {busca.totalPaginas}
              </span>
              <div className="flex gap-2">
                <Button variant="outline" size="sm" onClick={busca.paginaAnterior} disabled={busca.pagina === 0 || busca.carregando}>
                  <ChevronLeft className="w-4 h-4" /> Anterior
                </Button>
                <Button variant="outline" size="sm" onClick={busca.proximaPagina} disabled={busca.pagina + 1 >= busca.totalPaginas || busca.carregando}>
                  Próxima <ChevronRight className="w-4 h-4" />
                </Button>
              </div>
            </div>
          </div>
        )}
      </DialogContent>
    </Dialog>
  );
}
