import { db } from "@/shared/lib/supabase/db";
import type { OsrApontamento } from "../model/types";

/** Segmentos do cronômetro de todos os itens da OSR (mais antigos primeiro). */
export async function listarApontamentosDaOrdem(ordemId: string): Promise<OsrApontamento[]> {
  const { data, error } = await db
    .from("osr_apontamentos_tempo")
    .select("*, tecnico:rh_colaboradores!tecnico_id(nome, sigla_tecnico)")
    .eq("ordem_id", ordemId)
    .order("iniciado_em");
  if (error) throw error;
  return (data ?? []) as unknown as OsrApontamento[];
}

/** Segundos apontados: segmentos fechados + segmento aberto até "agora". */
export function segundosApontados(apontamentos: OsrApontamento[], agora: number = Date.now()): number {
  return apontamentos.reduce((total, a) => {
    if (a.pausado_em) return total + (a.duracao_segundos ?? 0);
    return total + Math.max(0, Math.floor((agora - new Date(a.iniciado_em).getTime()) / 1000));
  }, 0);
}

/** 01:02:03 */
export function formatarDuracao(segundos: number): string {
  const s = Math.max(0, Math.floor(segundos));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  return [h, m, r].map((n) => String(n).padStart(2, "0")).join(":");
}
