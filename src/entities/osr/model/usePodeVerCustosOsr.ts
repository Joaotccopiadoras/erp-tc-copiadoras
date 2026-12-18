import { useQuery } from "@tanstack/react-query";
import { podeVerCustosOsr } from "../api/pdfApi";

/** Permissão de ver custos da OSR (administrador ou acesso financeiro). Falso enquanto carrega. */
export function usePodeVerCustosOsr(): boolean {
  const { data } = useQuery({
    queryKey: ["osr", "pode-ver-custos"],
    queryFn: podeVerCustosOsr,
    staleTime: 5 * 60_000,
  });
  return data === true;
}
