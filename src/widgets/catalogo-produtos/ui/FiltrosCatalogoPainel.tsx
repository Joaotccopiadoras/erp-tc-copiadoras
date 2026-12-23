import { useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { Tags, X } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Label } from "@/shared/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { Switch } from "@/shared/components/ui/switch";
import { DOMINIOS, DominioSearchModal, type TipoDominio } from "@/entities/catalogo-dominio";
import { listarLocaisAtivos } from "@/entities/local-estoque";
import { CONDICOES_PRODUTO, TIPOS_ITEM } from "@/entities/produto";
import { alternar, FILTROS_INICIAIS, type EstadoFiltros } from "../model/filtros";

interface Props {
  filtros: EstadoFiltros;
  onChange: (f: EstadoFiltros) => void;
}

const TIPOS_DOMINIO: TipoDominio[] = ["MARCA_FABRICANTE", "CATEGORIA", "FAMILIA", "PERFIL"];
const TODOS = "__todos__";

function Chip({ ativo, onClick, children }: { ativo: boolean; onClick: () => void; children: ReactNode }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={ativo}
      className={`px-2.5 py-1 rounded-full text-xs font-medium border transition-colors ${
        ativo ? "bg-indigo-600 text-white border-indigo-600" : "bg-white text-slate-600 border-slate-200 hover:border-indigo-300"
      }`}
    >
      {children}
    </button>
  );
}

/** Filtros combinados do catálogo; tudo vai para o servidor em p_filtros. */
export function FiltrosCatalogoPainel({ filtros, onChange }: Props) {
  const [dominioAberto, setDominioAberto] = useState<TipoDominio | null>(null);
  const locais = useQuery({ queryKey: ["estoque", "locais-ativos"], queryFn: listarLocaisAtivos });
  const set = (parcial: Partial<EstadoFiltros>) => onChange({ ...filtros, ...parcial });

  const interruptores: { chave: keyof EstadoFiltros; rotulo: string }[] = [
    { chave: "apenasComSaldo", rotulo: filtros.localId ? "Com saldo no local" : "Com saldo" },
    { chave: "apenasNegativo", rotulo: "Saldo negativo" },
    { chave: "emRecondicionamento", rotulo: "Em recondicionamento" },
    { chave: "emCompra", rotulo: "Em compra" },
  ];

  return (
    <div className="space-y-4 rounded-xl border border-slate-200 bg-slate-50/60 p-4">
      <div className="grid gap-4 lg:grid-cols-2">
        <div className="space-y-1.5">
          <Label className="text-xs text-slate-500">Tipo</Label>
          <div className="flex flex-wrap gap-1.5">
            {TIPOS_ITEM.map((t) => (
              <Chip key={t.valor} ativo={filtros.tipos.includes(t.valor)} onClick={() => set({ tipos: alternar(filtros.tipos, t.valor) })}>
                {t.rotulo}
              </Chip>
            ))}
          </div>
        </div>
        <div className="space-y-1.5">
          <Label className="text-xs text-slate-500">Condição</Label>
          <div className="flex flex-wrap gap-1.5">
            {CONDICOES_PRODUTO.map((c) => (
              <Chip
                key={c.valor}
                ativo={filtros.condicoes.includes(c.valor)}
                onClick={() => set({ condicoes: alternar(filtros.condicoes, c.valor) })}
              >
                {c.rotulo}
              </Chip>
            ))}
          </div>
        </div>
      </div>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {TIPOS_DOMINIO.map((tipo) => {
          const sel = filtros.dominios[tipo];
          return (
            <div key={tipo} className="space-y-1.5 min-w-0">
              <Label className="text-xs text-slate-500">{DOMINIOS[tipo].singular}</Label>
              <div className="flex gap-1">
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={() => setDominioAberto(tipo)}
                  className={`flex-1 min-w-0 justify-start bg-white ${sel ? "text-slate-800" : "text-slate-400 font-normal"}`}
                >
                  <Tags className="w-3.5 h-3.5 mr-1.5 shrink-0" />
                  <span className="truncate">{sel?.nome ?? "Todas"}</span>
                </Button>
                {sel && (
                  <Button
                    type="button"
                    variant="ghost"
                    size="sm"
                    className="px-2"
                    aria-label={`Limpar ${DOMINIOS[tipo].singular}`}
                    onClick={() => set({ dominios: { ...filtros.dominios, [tipo]: undefined } })}
                  >
                    <X className="w-3.5 h-3.5" />
                  </Button>
                )}
              </div>
            </div>
          );
        })}
      </div>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] items-end">
        <div className="space-y-1.5 min-w-0">
          <Label className="text-xs text-slate-500">Local</Label>
          <Select value={filtros.localId ?? TODOS} onValueChange={(v) => set({ localId: v === TODOS ? null : v })}>
            <SelectTrigger className="bg-white h-9">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value={TODOS}>Todos os locais</SelectItem>
              {(locais.data ?? []).map((l) => (
                <SelectItem key={l.id} value={l.id}>
                  {l.nome}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        </div>
        <div className="space-y-1.5 min-w-0">
          <Label className="text-xs text-slate-500">Situação do cadastro</Label>
          <Select value={filtros.status} onValueChange={(v) => set({ status: v as EstadoFiltros["status"] })}>
            <SelectTrigger className="bg-white h-9">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <SelectItem value="ATIVOS">Ativos</SelectItem>
              <SelectItem value="INATIVOS">Inativos</SelectItem>
              <SelectItem value="TODOS">Todos</SelectItem>
            </SelectContent>
          </Select>
        </div>
        <Button type="button" variant="ghost" size="sm" onClick={() => onChange(FILTROS_INICIAIS)} className="text-slate-500">
          Limpar filtros
        </Button>
      </div>

      <div className="flex flex-wrap gap-x-6 gap-y-2">
        {interruptores.map((i) => (
          <label key={i.chave} className="flex items-center gap-2 text-sm text-slate-700 cursor-pointer">
            <Switch checked={filtros[i.chave] as boolean} onCheckedChange={(v) => set({ [i.chave]: v } as Partial<EstadoFiltros>)} />
            {i.rotulo}
          </label>
        ))}
      </div>

      {dominioAberto && (
        <DominioSearchModal
          tipo={dominioAberto}
          isOpen
          onClose={() => setDominioAberto(null)}
          onSelect={(d) => set({ dominios: { ...filtros.dominios, [dominioAberto]: d } })}
        />
      )}
    </div>
  );
}
