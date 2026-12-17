const moeda = new Intl.NumberFormat("pt-BR", { style: "currency", currency: "BRL" });

/** R$ 1.234,56 */
export function formatarMoeda(valor: number | string | null | undefined): string {
  const n = typeof valor === "string" ? parseFloat(valor) : valor;
  return moeda.format(Number.isFinite(n as number) ? (n as number) : 0);
}

/** DD/MM/AAAA */
export function formatarData(valor: string | Date | null | undefined): string {
  if (!valor) return "—";
  const d = valor instanceof Date ? valor : new Date(valor);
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
