/**
 * Validação de e-mail do ERP. Mesma regra de public.fn_osr_email_valido
 * (migration 20261218_osr_fase4_e4): sem espaços, domínio com extensão
 * de 2+ letras, até 254 caracteres.
 */
export const REGEX_EMAIL = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$/;

export function emailValido(valor: string | null | undefined): boolean {
  const email = (valor ?? "").trim();
  return email.length > 0 && email.length <= 254 && REGEX_EMAIL.test(email);
}

/** Forma gravada: sem espaços nas pontas e em minúsculas. */
export function normalizarEmail(valor: string | null | undefined): string {
  return (valor ?? "").trim().toLowerCase();
}
