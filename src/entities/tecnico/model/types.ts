/** Técnico = colaborador de rh_colaboradores com perfil_operacional 'Técnico'. */
export interface Tecnico {
  id: string;
  nome: string;
  cargo: string | null;
  sigla_tecnico: string | null;
  /** Valor-hora de CUSTO (R$). */
  valor_hora: number | null;
  valor_hora_oportunidade: number | null;
}

export const PERFIL_TECNICO = "Técnico";

export const REGEX_SIGLA_TECNICO = /^[A-Z]{2}$/;
