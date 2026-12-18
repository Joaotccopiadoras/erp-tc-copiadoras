import { useEffect, useMemo, useState } from "react";
import { segundosApontados } from "../api/apontamentosApi";
import type { OsrApontamento } from "./types";

/** Segundos apontados no item, atualizados a cada 1 s enquanto houver segmento aberto. */
export function useSegundosApontados(apontamentos: OsrApontamento[] | undefined) {
  const lista = useMemo(() => apontamentos ?? [], [apontamentos]);
  const aberto = lista.find((a) => !a.pausado_em) ?? null;
  const [agora, setAgora] = useState(() => Date.now());

  useEffect(() => {
    if (!aberto) return;
    const t = setInterval(() => setAgora(Date.now()), 1000);
    return () => clearInterval(t);
  }, [aberto]);

  return { segundos: segundosApontados(lista, agora), aberto, total: lista.length };
}
