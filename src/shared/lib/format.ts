const moeda = new Intl.NumberFormat("pt-BR", { style: "currency", currency: "BRL" });

/** R$ 1.234,56 */
export function formatarMoeda(valor: number | string | null | undefined): string {
  const n = typeof valor === "string" ? parseFloat(valor) : valor;
  return moeda.format(Number.isFinite(n as number) ? (n as number) : 0);
}

/** DD/MM/AAAA */
export function formatarData(valor: string | Date | null | undefined): string {
  if (!valor) return "—";
  // "AAAA-MM-DD" (coluna date) é data local: new Date() leria como UTC e
  // mostraria o dia anterior no fuso de Brasília.
  const soData = typeof valor === "string" ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(valor) : null;
  const d = soData
    ? new Date(Number(soData[1]), Number(soData[2]) - 1, Number(soData[3]))
    : valor instanceof Date
      ? valor
      : new Date(valor);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleDateString("pt-BR");
}

/** DD/MM/AAAA HH:mm */
export function formatarDataHora(valor: string | Date | null | undefined): string {
  if (!valor) return "—";
  const d = valor instanceof Date ? valor : new Date(valor);
  if (Number.isNaN(d.getTime())) return "—";
  return `${d.toLocaleDateString("pt-BR")} ${d.toLocaleTimeString("pt-BR", { hour: "2-digit", minute: "2-digit" })}`;
}

/** Converte "15,50" ou "15.50" em número (0 se inválido). */
export function parseDecimalBR(valor: string | number | null | undefined): number {
  if (typeof valor === "number") return Number.isFinite(valor) ? valor : 0;
  if (!valor) return 0;
  const texto = valor.trim();
  // "1.234,56" → 1234.56 · "15,50" → 15.5 · "15.50" → 15.5
  const normalizado = texto.includes(",") ? texto.replace(/\./g, "").replace(",", ".") : texto;
  const n = parseFloat(normalizado);
  return Number.isFinite(n) ? n : 0;
}

/** 1.234,5 (até 3 casas, sem zeros à direita) */
export function formatarQuantidade(valor: number | string | null | undefined): string {
  const n = typeof valor === "string" ? parseFloat(valor) : valor;
  return (Number.isFinite(n as number) ? (n as number) : 0).toLocaleString("pt-BR", { maximumFractionDigits: 3 });
}

/** Número para campo de texto: vírgula decimal, até 4 casas, 0 vira vazio ("12,5"). */
export function paraCampoDecimal(valor: number | null | undefined): string {
  return valor ? String(Math.round(valor * 10000) / 10000).replace(".", ",") : "";
}
