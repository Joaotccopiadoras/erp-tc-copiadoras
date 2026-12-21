import { useMemo, useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { AlertTriangle, CalendarRange, Info, Loader2 } from "lucide-react";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { formatarData, formatarMoeda } from "@/shared/lib/format";
import { mensagemErro } from "@/shared/lib/supabase/db";
import {
  buscarDefeitosIndicador,
  buscarMakeOrBuy,
  buscarReincidenciasIndicador,
  buscarResumoIndicadores,
  buscarTecnicosIndicador,
  type OsrIndDefeito,
  type OsrIndMakeOrBuy,
  type OsrIndReincidencia,
  type OsrIndTecnico,
  type PeriodoIndicadores,
} from "@/entities/osr";
import {
  OPCOES_PERIODO,
  formatarDiaIso,
  periodoDaOpcao,
  validarPeriodo,
  type OpcaoPeriodo,
} from "../model/periodo";
import { ListaIndicador, type Coluna } from "./ListaIndicador";

type Lista = "make" | "defeitos" | "reincidencias" | "tecnicos";

const LISTAS: { id: Lista; rotulo: string }[] = [
  { id: "make", rotulo: "Make or buy" },
  { id: "defeitos", rotulo: "Defeitos" },
  { id: "reincidencias", rotulo: "Reincidências" },
  { id: "tecnicos", rotulo: "Técnicos" },
];

const pct = (v: number | null | undefined) => (v == null ? "—" : `${Number(v).toLocaleString("pt-BR")}%`);
const qtd = (v: number | null | undefined) => (v == null ? "—" : Number(v).toLocaleString("pt-BR"));
const moedaOuTraco = (v: number | null | undefined) => (v == null ? "—" : formatarMoeda(v));

/** Minutos em "2h 05min" / "35 min". */
function minutos(v: number | null | undefined): string {
  if (v == null) return "—";
  const m = Math.round(Number(v));
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}min`;
}

const COLUNAS_MAKE: Coluna<OsrIndMakeOrBuy>[] = [
  {
    titulo: "Produto final",
    render: (l) => (
      <div className="min-w-0">
        {l.sku && <p className="text-xs font-mono font-semibold text-slate-600">{l.sku}</p>}
        <p className="text-slate-900 line-clamp-2 break-words" title={l.produto_nome}>
          {l.alerta && <AlertTriangle className="w-3.5 h-3.5 text-amber-600 inline mr-1 -mt-0.5" />}
          {l.produto_nome}
        </p>
      </div>
    ),
  },
  { titulo: "Qtd.", numero: true, render: (l) => qtd(l.quantidade) },
  { titulo: "Custo real médio", numero: true, render: (l) => formatarMoeda(l.custo_real_medio) },
  { titulo: "Custo base (compra)", numero: true, render: (l) => moedaOuTraco(l.custo_base) },
  {
    titulo: "Diferença",
    numero: true,
    render: (l) =>
      l.diferenca == null ? (
        <span className="text-slate-400">Sem custo base</span>
      ) : (
        <span className={l.alerta ? "text-amber-700 font-semibold" : "text-emerald-700"}>
          {l.diferenca > 0 ? "+" : ""}
          {formatarMoeda(l.diferenca)} ({pct(l.diferenca_pct)})
        </span>
      ),
  },
];

const COLUNAS_DEFEITOS: Coluna<OsrIndDefeito>[] = [
  {
    titulo: "Defeito",
    render: (l) => (
      <div className="min-w-0">
        {l.codigo && <p className="text-xs font-mono font-semibold text-slate-600">{l.codigo}</p>}
        <p className="text-slate-900 break-words">{l.defeito}</p>
        {l.categoria && <p className="text-[11px] text-slate-500">{l.categoria}</p>}
      </div>
    ),
  },
  { titulo: "Ocorrências", numero: true, render: (l) => qtd(l.ocorrencias) },
  { titulo: "Descartes", numero: true, render: (l) => qtd(l.descartes) },
  { titulo: "% descarte", numero: true, render: (l) => pct(l.pct_descarte) },
  { titulo: "Custo real médio", numero: true, render: (l) => moedaOuTraco(l.custo_real_medio) },
];

const COLUNAS_REINC: Coluna<OsrIndReincidencia>[] = [
  {
    titulo: "Nº de série",
    render: (l) => (
      <div className="min-w-0">
        <p className="font-mono font-semibold text-slate-800">{l.numero_serie}</p>
        <p className="text-xs text-slate-600 line-clamp-1" title={l.descricao ?? undefined}>
          {l.descricao ?? "—"}
        </p>
        {l.descartado && <p className="text-[11px] font-semibold text-red-600">Descartado</p>}
      </div>
    ),
  },
  { titulo: "Cliente", classe: "max-w-[200px] truncate", render: (l) => <span title={l.cliente_nome}>{l.cliente_nome}</span> },
  { titulo: "No período", numero: true, render: (l) => qtd(l.passagens_periodo) },
  { titulo: "Passagens", numero: true, render: (l) => qtd(l.passagens_total) },
  {
    titulo: "Intervalo",
    numero: true,
    render: (l) => (l.dias_desde_anterior == null ? "—" : `${l.dias_desde_anterior} dia(s)`),
  },
  { titulo: "Última entrada", numero: true, render: (l) => formatarData(l.ultima_entrada) },
  { titulo: "Defeitos", classe: "text-xs text-slate-600 max-w-[220px]", render: (l) => l.defeitos ?? "—" },
  { titulo: "Custo real total", numero: true, render: (l) => moedaOuTraco(l.custo_real_total) },
];

const COLUNAS_TECNICOS: Coluna<OsrIndTecnico>[] = [
  {
    titulo: "Técnico",
    render: (l) => (
      <span>
        {l.sigla && <span className="font-mono font-bold mr-1">{l.sigla}</span>}
        {l.tecnico_nome}
      </span>
    ),
  },
  { titulo: "Tipo", render: (l) => l.tipo_item },
  { titulo: "Itens", numero: true, render: (l) => `${qtd(l.concluidos)} ok · ${qtd(l.descartados)} desc.` },
  { titulo: "Custo real médio", numero: true, render: (l) => moedaOuTraco(l.custo_real_medio) },
  { titulo: "Oportunidade média", numero: true, render: (l) => moedaOuTraco(l.oportunidade_media) },
  { titulo: "Tempo médio", numero: true, render: (l) => minutos(l.tempo_medio_min) },
];

function Cartao({ titulo, valor, detalhe, tom = "slate" }: { titulo: string; valor: ReactNode; detalhe?: ReactNode; tom?: "slate" | "red" | "emerald" }) {
  const cor = tom === "red" ? "text-red-700" : tom === "emerald" ? "text-emerald-700" : "text-slate-900";
  return (
    <div className="bg-white rounded-xl border border-slate-200 shadow-sm p-4 min-w-0">
      <p className="text-[11px] font-bold uppercase text-slate-500">{titulo}</p>
      <p className={`text-2xl font-black tabular-nums mt-1 ${cor}`}>{valor}</p>
      {detalhe && <p className="text-xs text-slate-500 mt-1">{detalhe}</p>}
    </div>
  );
}

/** Aba "Indicadores" (somente com permissão de ver custos; o servidor também recusa). */
export function IndicadoresPainel() {
  const [opcao, setOpcao] = useState<OpcaoPeriodo>("mes");
  const [rascunho, setRascunho] = useState<PeriodoIndicadores>(() => periodoDaOpcao("30d", { inicio: "", fim: "" }));
  const [personalizado, setPersonalizado] = useState<PeriodoIndicadores>(rascunho);
  const [lista, setLista] = useState<Lista>("make");

  const periodo = useMemo(() => periodoDaOpcao(opcao, personalizado), [opcao, personalizado]);
  const erroRascunho = validarPeriodo(rascunho);

  const resumo = useQuery({
    queryKey: ["osr", "indicadores", "resumo", periodo.inicio, periodo.fim],
    queryFn: () => buscarResumoIndicadores(periodo),
    staleTime: 60_000,
  });
  const r = resumo.data;

  return (
    <div className="space-y-4">
      <div className="bg-white rounded-xl border border-slate-200 shadow-sm p-3 flex flex-col lg:flex-row lg:items-end gap-3">
        <div className="flex flex-wrap gap-1 bg-slate-100 p-1 rounded-lg w-fit">
          {OPCOES_PERIODO.map((o) => (
            <button
              key={o.id}
              type="button"
              onClick={() => setOpcao(o.id)}
              className={`px-3 py-1.5 text-sm font-semibold rounded-md ${
                opcao === o.id ? "bg-white shadow-sm text-indigo-700" : "text-slate-600"
              }`}
            >
              {o.rotulo}
            </button>
          ))}
        </div>
        {opcao === "personalizado" && (
          <div className="flex flex-wrap items-end gap-2">
            <label className="space-y-1">
              <span className="text-[11px] font-bold uppercase text-slate-500">De</span>
              <Input
                type="date"
                value={rascunho.inicio}
                onChange={(e) => setRascunho((p) => ({ ...p, inicio: e.target.value }))}
                className="bg-white"
              />
            </label>
            <label className="space-y-1">
              <span className="text-[11px] font-bold uppercase text-slate-500">Até</span>
              <Input
                type="date"
                value={rascunho.fim}
                onChange={(e) => setRascunho((p) => ({ ...p, fim: e.target.value }))}
                className="bg-white"
              />
            </label>
            <Button onClick={() => setPersonalizado(rascunho)} disabled={!!erroRascunho}>
              Aplicar
            </Button>
            {erroRascunho && <p className="text-xs text-red-600 w-full">{erroRascunho}</p>}
          </div>
        )}
        <p className="lg:ml-auto text-sm text-slate-600 flex items-center gap-2">
          <CalendarRange className="w-4 h-4 text-slate-400" />
          {formatarDiaIso(periodo.inicio)} a {formatarDiaIso(periodo.fim)}
          <span className="text-xs text-slate-400">(horário de Belém)</span>
        </p>
      </div>

      {resumo.error ? (
        <p className="text-sm text-red-600 bg-red-50 border border-red-200 rounded-lg p-3">
          Erro ao carregar os indicadores: {mensagemErro(resumo.error)}
        </p>
      ) : !r ? (
        <Loader2 className="w-5 h-5 animate-spin mx-auto my-8 text-slate-400" />
      ) : (
        <>
          <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
            <Cartao
              titulo="Itens finalizados"
              valor={qtd(r.volume.itens_finalizados)}
              detalhe={`${qtd(r.volume.ordens_concluidas)} OSR concluída(s)`}
            />
            <Cartao
              titulo="Sucesso"
              tom="emerald"
              valor={pct(r.volume.taxa_sucesso_pct)}
              detalhe={`${qtd(r.volume.itens_concluidos)} recondicionado(s)`}
            />
            <Cartao
              titulo="Descarte"
              tom="red"
              valor={pct(r.volume.taxa_descarte_pct)}
              detalhe={`${qtd(r.volume.itens_descartados)} descartado(s) · ${qtd(r.volume.condenados_triagem)} condenado(s) na triagem`}
            />
            <Cartao
              titulo="Tempo médio"
              valor={minutos(r.tempo.medio_min)}
              detalhe={`por item recondicionado · descarte ${minutos(r.tempo.medio_descarte_min)}`}
            />
            <Cartao
              titulo="Custo real total"
              valor={formatarMoeda(r.custo_real.total)}
              detalhe={`Insumos ${formatarMoeda(r.custo_real.insumos)} + mão de obra ${formatarMoeda(r.custo_real.mao_obra)}`}
            />
            <Cartao titulo="Custo real médio" valor={moedaOuTraco(r.custo_real.medio)} detalhe="por item recondicionado" />
            <Cartao
              titulo="Perda líquida de descarte"
              tom="red"
              valor={formatarMoeda(r.perda_descarte.total)}
              detalhe={`Insumos ${formatarMoeda(r.perda_descarte.insumos)} + mão de obra ${formatarMoeda(r.perda_descarte.mao_obra)}`}
            />
            <Cartao
              titulo="Reincidência"
              valor={pct(r.reincidencia.taxa_pct)}
              detalhe={`${qtd(r.reincidencia.ativos_reincidentes)} de ${qtd(r.reincidencia.ativos_finalizados)} ativo(s) com 2+ passagens`}
            />
          </div>

          <div className="rounded-xl border border-dashed border-indigo-200 bg-indigo-50/40 p-4 flex flex-col sm:flex-row sm:items-center gap-3">
            <div className="flex-1 min-w-0">
              <p className="text-[11px] font-bold uppercase text-indigo-700">Custo de oportunidade (à parte)</p>
              <p className="text-xs text-slate-600 flex items-start gap-1 mt-1">
                <Info className="w-3.5 h-3.5 mt-0.5 shrink-0" /> {r.oportunidade.observacao}
              </p>
            </div>
            <div className="flex gap-6">
              <div>
                <p className="text-[11px] text-slate-500">Total</p>
                <p className="text-lg font-black tabular-nums text-indigo-900">{formatarMoeda(r.oportunidade.total)}</p>
              </div>
              <div>
                <p className="text-[11px] text-slate-500">Médio por item</p>
                <p className="text-lg font-black tabular-nums text-indigo-900">{moedaOuTraco(r.oportunidade.medio)}</p>
              </div>
            </div>
          </div>

          {r.volume.itens_custo_parcial > 0 && (
            <p className="text-xs text-amber-700 flex items-center gap-1">
              <AlertTriangle className="w-3.5 h-3.5" />
              {r.volume.itens_custo_parcial} item(ns) sem mão de obra fechada: custo calculado pelos apontamentos.
            </p>
          )}
        </>
      )}

      <div className="flex flex-wrap gap-1 bg-slate-100 p-1 rounded-lg w-fit">
        {LISTAS.map((l) => (
          <button
            key={l.id}
            type="button"
            onClick={() => setLista(l.id)}
            className={`px-3 py-1.5 text-sm font-semibold rounded-md ${
              lista === l.id ? "bg-white shadow-sm text-indigo-700" : "text-slate-600"
            }`}
          >
            {l.rotulo}
          </button>
        ))}
      </div>

      {lista === "make" ? (
        <ListaIndicador
          key="make"
          chave="make-or-buy"
          periodo={periodo}
          buscar={buscarMakeOrBuy}
          colunas={COLUNAS_MAKE}
          chaveLinha={(l) => l.produto_id}
          tituloCartao={(l) => l.produto_nome}
          destaque={(l) => l.alerta}
          placeholder="Buscar produto ou SKU..."
          vazio="Nenhum item recondicionado com produto final no período."
        />
      ) : lista === "defeitos" ? (
        <ListaIndicador
          key="defeitos"
          chave="defeitos"
          periodo={periodo}
          buscar={buscarDefeitosIndicador}
          colunas={COLUNAS_DEFEITOS}
          chaveLinha={(l) => l.defeito_id ?? "sem-defeito"}
          tituloCartao={(l) => l.defeito}
          placeholder="Buscar defeito ou código..."
          vazio="Nenhum item finalizado no período."
        />
      ) : lista === "reincidencias" ? (
        <ListaIndicador
          key="reincidencias"
          chave="reincidencias"
          periodo={periodo}
          buscar={buscarReincidenciasIndicador}
          colunas={COLUNAS_REINC}
          chaveLinha={(l) => l.ativo_id}
          tituloCartao={(l) => <span className="font-mono">{l.numero_serie}</span>}
          placeholder="Buscar nº de série ou produto..."
          vazio="Nenhum ativo reincidente no período."
        />
      ) : (
        <ListaIndicador
          key="tecnicos"
          chave="tecnicos"
          periodo={periodo}
          buscar={buscarTecnicosIndicador}
          colunas={COLUNAS_TECNICOS}
          chaveLinha={(l) => `${l.tecnico_id ?? "sem"}-${l.tipo_item}`}
          tituloCartao={(l) => `${l.tecnico_nome} · ${l.tipo_item}`}
          placeholder="Buscar técnico, sigla ou tipo..."
          vazio="Nenhum item finalizado no período."
        />
      )}
    </div>
  );
}
