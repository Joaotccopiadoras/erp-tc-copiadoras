/** Selo do status de um envio de e-mail (cores de STATUS_ENVIO_CLASSE). */
export function SeloEnvio({ rotulo, classe }: { rotulo: string; classe: string }) {
  return <span className={`text-[10px] font-bold uppercase px-1.5 py-0.5 rounded border ${classe}`}>{rotulo}</span>;
}
