import { useState } from "react";
import { Loader2, Pencil, Plus, Save } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Label } from "@/shared/components/ui/label";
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
import type { LocalEstoque } from "@/entities/local-estoque";
import type { LocalEstoqueForm } from "../api/salvarLocal";
import { useSalvarLocal, validarLocal } from "../model/useSalvarLocal";

const VAZIO: LocalEstoqueForm = {
  nome: "",
  codigo: "",
  descricao: "",
  permite_venda: false,
  padrao_entrada: false,
  padrao_osr: false,
};

function ChaveOpcao({
  rotulo,
  ajuda,
  marcado,
  desabilitado,
  onChange,
}: {
  rotulo: string;
  ajuda: string;
  marcado: boolean;
  desabilitado?: boolean;
  onChange: (v: boolean) => void;
}) {
  return (
    <label className={`flex items-start justify-between gap-3 rounded-lg border p-3 ${desabilitado ? "opacity-60" : "cursor-pointer"}`}>
      <span className="min-w-0">
        <span className="block text-sm font-semibold text-slate-800">{rotulo}</span>
        <span className="block text-xs text-slate-500">{ajuda}</span>
      </span>
      <Switch checked={marcado} onCheckedChange={onChange} disabled={desabilitado} />
    </label>
  );
}

/** Cria (sem `local`) ou edita um local de estoque. */
export function LocalEstoqueDialog({ local }: { local?: LocalEstoque }) {
  const salvar = useSalvarLocal();
  const [aberto, setAberto] = useState(false);
  const [form, setForm] = useState<LocalEstoqueForm>(VAZIO);
  const [erro, setErro] = useState<string | null>(null);
  const editando = !!local;
  const inativo = editando && !local.ativo;

  const abrir = () => {
    setForm(
      local
        ? {
            nome: local.nome,
            codigo: local.codigo ?? "",
            descricao: local.descricao ?? "",
            permite_venda: local.permite_venda,
            padrao_entrada: local.padrao_entrada,
            padrao_osr: local.padrao_osr,
          }
        : VAZIO,
    );
    setErro(null);
    setAberto(true);
  };

  const confirmar = () => {
    const e = validarLocal(form);
    setErro(e);
    if (e) return;
    salvar.mutate({ form, id: local?.id }, { onSuccess: () => setAberto(false) });
  };

  const set = <K extends keyof LocalEstoqueForm>(campo: K, valor: LocalEstoqueForm[K]) =>
    setForm((f) => ({ ...f, [campo]: valor }));

  return (
    <>
      {editando ? (
        <Button size="sm" variant="ghost" onClick={abrir} className="h-8 px-2 gap-1 text-slate-600" title="Editar local">
          <Pencil className="w-4 h-4" /> <span className="sr-only sm:not-sr-only">Editar</span>
        </Button>
      ) : (
        <Button onClick={abrir} className="gap-2 bg-indigo-600 hover:bg-indigo-700 text-white">
          <Plus className="w-4 h-4" /> Novo local
        </Button>
      )}

      <Dialog open={aberto} onOpenChange={(v) => !salvar.isPending && setAberto(v)}>
        <DialogContent className="max-w-[calc(100vw-2rem)] sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>{editando ? "Editar local de estoque" : "Novo local de estoque"}</DialogTitle>
            <DialogDescription>
              Só um local pode ser o padrão de entrada e só um o padrão da OSR: ao marcar, o anterior deixa de ser.
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_10rem] gap-3">
              <div className="space-y-1.5">
                <Label htmlFor="local-nome">Nome *</Label>
                <Input
                  id="local-nome"
                  value={form.nome}
                  maxLength={80}
                  onChange={(e) => set("nome", e.target.value)}
                  placeholder="Ex.: ShowRoom"
                />
              </div>
              <div className="space-y-1.5">
                <Label htmlFor="local-codigo">Código</Label>
                <Input
                  id="local-codigo"
                  value={form.codigo}
                  maxLength={30}
                  onChange={(e) => set("codigo", e.target.value.toUpperCase())}
                  placeholder="SHOWROOM"
                  className="font-mono"
                />
              </div>
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="local-descricao">Descrição</Label>
              <Textarea
                id="local-descricao"
                value={form.descricao}
                onChange={(e) => set("descricao", e.target.value)}
                rows={2}
                placeholder="Para que serve este local (opcional)"
              />
            </div>

            <div className="space-y-2">
              <ChaveOpcao
                rotulo="Permite venda"
                ajuda="O saldo deste local pode ser vendido."
                marcado={form.permite_venda}
                onChange={(v) => set("permite_venda", v)}
              />
              <ChaveOpcao
                rotulo="Padrão de entrada"
                ajuda="Sugerido ao lançar entradas de mercadoria."
                marcado={form.padrao_entrada}
                desabilitado={inativo}
                onChange={(v) => set("padrao_entrada", v)}
              />
              <ChaveOpcao
                rotulo="Padrão da OSR"
                ajuda="Sugerido para a bancada do Recondicionamento."
                marcado={form.padrao_osr}
                desabilitado={inativo}
                onChange={(v) => set("padrao_osr", v)}
              />
              {inativo && <p className="text-xs text-amber-700">Local inativo não pode ser padrão. Ative-o antes.</p>}
            </div>

            {erro && <p className="rounded-md border border-red-200 bg-red-50 p-2 text-sm text-red-700">{erro}</p>}
          </div>

          <DialogFooter>
            <Button variant="outline" onClick={() => setAberto(false)} disabled={salvar.isPending}>
              Cancelar
            </Button>
            <Button onClick={confirmar} disabled={salvar.isPending} className="gap-2 bg-indigo-600 hover:bg-indigo-700 text-white">
              {salvar.isPending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
              Salvar
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}
