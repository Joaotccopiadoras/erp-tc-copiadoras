import { useState } from "react";
import { Hash, Plus, Printer, Trash2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { ModeloSearchModal, rotuloModelo } from "@/entities/catalogo-dominio";
import { TIPOS_CODIGO_ALT, type ProdutoFicha, type TipoCodigoAlt } from "@/entities/produto";
import type { ProdutoFormularioState } from "../model/useProdutoFormulario";
import { Campo } from "./Campo";

interface Props {
  estado: ProdutoFormularioState;
  ficha: ProdutoFicha | null;
}

/** Códigos alternativos (1:N) e modelos de equipamento compatíveis (N:N). */
export function AbaCodigosCompatibilidade({ estado, ficha }: Props) {
  const { form, set } = estado;
  const [codigo, setCodigo] = useState("");
  const [tipo, setTipo] = useState<TipoCodigoAlt>("PART_NUMBER_EQUIVALENTE");
  const [observacao, setObservacao] = useState("");
  const [buscandoModelo, setBuscandoModelo] = useState(false);
  const duplicado = form.codigos_alt.some((c) => c.codigo.trim().toLowerCase() === codigo.trim().toLowerCase());

  const adicionarCodigo = () => {
    const c = codigo.trim();
    if (!c || duplicado) return;
    set("codigos_alt", [...form.codigos_alt, { codigo: c, tipo, observacao: observacao.trim() || null }]);
    setCodigo("");
    setObservacao("");
  };

  return (
    <div className="space-y-8">
      <section className="space-y-3">
        <div>
          <h3 className="font-bold text-slate-800 flex items-center gap-2">
            <Hash className="w-4 h-4 text-indigo-600" /> Códigos alternativos
          </h3>
          <p className="text-xs text-slate-500">PN equivalentes e códigos de fornecedor entram na busca do catálogo.</p>
        </div>

        <div className="grid gap-2 sm:grid-cols-[minmax(0,1fr)_200px_minmax(0,1fr)_auto] items-end">
          <Campo rotulo="Código" htmlFor="alt-cod">
            <Input
              id="alt-cod"
              maxLength={80}
              value={codigo}
              onChange={(e) => setCodigo(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter") {
                  e.preventDefault();
                  adicionarCodigo();
                }
              }}
              className="font-mono"
            />
          </Campo>
          <Campo rotulo="Tipo">
            <Select value={tipo} onValueChange={(v) => setTipo(v as TipoCodigoAlt)}>
              <SelectTrigger>
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {TIPOS_CODIGO_ALT.map((t) => (
                  <SelectItem key={t.valor} value={t.valor}>
                    {t.rotulo}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </Campo>
          <Campo rotulo="Observação (opcional)" htmlFor="alt-obs">
            <Input id="alt-obs" maxLength={200} value={observacao} onChange={(e) => setObservacao(e.target.value)} />
          </Campo>
          <Button type="button" onClick={adicionarCodigo} disabled={!codigo.trim() || duplicado} className="gap-1">
            <Plus className="w-4 h-4" /> Adicionar
          </Button>
        </div>
        {duplicado && codigo.trim() && <p className="text-xs text-amber-700">Este código já está na lista.</p>}

        {form.codigos_alt.length === 0 ? (
          <p className="text-sm text-slate-400 italic">Nenhum código alternativo.</p>
        ) : (
          <ul className="divide-y divide-slate-100 rounded-lg border border-slate-200 bg-white">
            {form.codigos_alt.map((c, i) => (
              <li key={`${c.codigo}-${i}`} className="flex items-center gap-3 px-3 py-2">
                <span className="font-mono font-semibold text-slate-800">{c.codigo}</span>
                <span className="text-[10px] uppercase font-bold text-indigo-700 bg-indigo-50 border border-indigo-100 rounded px-1.5 py-0.5">
                  {TIPOS_CODIGO_ALT.find((t) => t.valor === c.tipo)?.rotulo ?? c.tipo}
                </span>
                {c.observacao && <span className="text-xs text-slate-500 truncate">{c.observacao}</span>}
                <Button
                  type="button"
                  variant="ghost"
                  size="sm"
                  className="ml-auto text-red-600 hover:text-red-700"
                  aria-label={`Remover código ${c.codigo}`}
                  onClick={() => set("codigos_alt", form.codigos_alt.filter((_, j) => j !== i))}
                >
                  <Trash2 className="w-4 h-4" />
                </Button>
              </li>
            ))}
          </ul>
        )}
      </section>

      <section className="space-y-3">
        <div className="flex flex-wrap items-end justify-between gap-2">
          <div>
            <h3 className="font-bold text-slate-800 flex items-center gap-2">
              <Printer className="w-4 h-4 text-indigo-600" /> Modelos compatíveis
            </h3>
            <p className="text-xs text-slate-500">Equipamentos em que este item serve. Busque ou cadastre um modelo novo.</p>
          </div>
          <Button type="button" variant="outline" onClick={() => setBuscandoModelo(true)} className="gap-1">
            <Plus className="w-4 h-4" /> Adicionar modelo
          </Button>
        </div>
        {ficha?.modelo_legado && (
          <p className="text-xs text-slate-500 bg-slate-50 border border-slate-200 rounded-md px-3 py-2">
            Texto do cadastro antigo: <strong>{ficha.modelo_legado}</strong>. Cadastre os modelos acima para usar a compatibilidade estruturada.
          </p>
        )}
        {form.modelos.length === 0 ? (
          <p className="text-sm text-slate-400 italic">Nenhum modelo vinculado.</p>
        ) : (
          <div className="flex flex-wrap gap-2">
            {form.modelos.map((m) => (
              <span key={m.id} className="inline-flex items-center gap-1 rounded-full border border-slate-200 bg-white pl-3 pr-1 py-1 text-sm">
                {rotuloModelo(m)}
                <button
                  type="button"
                  onClick={() => set("modelos", form.modelos.filter((x) => x.id !== m.id))}
                  className="rounded-full p-1 text-slate-400 hover:bg-red-50 hover:text-red-600"
                  aria-label={`Remover ${rotuloModelo(m)}`}
                >
                  <Trash2 className="w-3.5 h-3.5" />
                </button>
              </span>
            ))}
          </div>
        )}
        <ModeloSearchModal
          isOpen={buscandoModelo}
          onClose={() => setBuscandoModelo(false)}
          selecionados={form.modelos.map((m) => m.id)}
          onSelect={(m) => {
            estado.atualizar((f) =>
              f.modelos.some((x) => x.id === m.id) ? f : { ...f, modelos: [...f.modelos, { id: m.id, nome: m.nome, marca_nome: m.marca_nome }] },
            );
          }}
        />
      </section>
    </div>
  );
}
