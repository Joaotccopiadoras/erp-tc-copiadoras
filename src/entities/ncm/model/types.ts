/** NCM do catálogo da empresa (log_ncms). */
export interface Ncm {
  id: string;
  codigo: string;
  grupo: string;
  descricao: string | null;
  cest_padrao: string | null;
  ativo: boolean;
}

export interface NcmEntrada {
  codigo: string;
  grupo: string;
  descricao: string | null;
  cest_padrao: string | null;
}

/** 84433113 → 8443.31.13 */
export function formatarNcm(codigo: string | null | undefined): string {
  const d = (codigo ?? "").replace(/\D/g, "");
  return d.length === 8 ? `${d.slice(0, 4)}.${d.slice(4, 6)}.${d.slice(6)}` : d;
}

/** Mesmas regras dos CHECKs de log_ncms; null = válido. */
export function validarNcm(e: NcmEntrada): string | null {
  if (!/^\d{8}$/.test(e.codigo)) return "O código NCM deve ter 8 dígitos.";
  const grupo = e.grupo.trim();
  if (grupo.length < 1 || grupo.length > 120) return "Informe o grupo (até 120 caracteres).";
  if (e.descricao && e.descricao.length > 500) return "A descrição pode ter até 500 caracteres.";
  if (e.cest_padrao && !/^\d{7}$/.test(e.cest_padrao)) return "O CEST padrão deve ter 7 dígitos.";
  return null;
}
