import { segmentarNumeroSerie } from "../model/numeroSerie";

const SEGMENTOS = [
  { chave: "empresa", titulo: "Empresa", cor: "text-slate-800" },
  { chave: "origem", titulo: "Origem da carcaça", cor: "text-amber-700" },
  { chave: "sigla", titulo: "Sigla do técnico", cor: "text-indigo-700" },
  { chave: "cliente", titulo: "Código do cliente", cor: "text-blue-700" },
  { chave: "mmaa", titulo: "Mês/ano", cor: "text-slate-500" },
  { chave: "sequencia", titulo: "Sequência", cor: "text-emerald-700" },
] as const;

/** Exibe o nº de série com os 6 segmentos destacados (sem separadores no valor). */
export function NumeroSerieTag({ numero }: { numero: string | null | undefined }) {
  const seg = segmentarNumeroSerie(numero);
  if (!numero) return <span className="text-xs italic text-slate-400">Sem nº de série</span>;
  if (!seg) return <span className="font-mono text-xs font-bold">{numero}</span>;
  return (
    <span className="font-mono text-xs font-black tracking-wide bg-white border border-slate-200 rounded px-1.5 py-0.5 select-all">
      {SEGMENTOS.map((s) => (
        <span key={s.chave} className={s.cor} title={s.titulo}>
          {seg[s.chave]}
        </span>
      ))}
    </span>
  );
}
