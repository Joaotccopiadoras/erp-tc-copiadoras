/**
 * Abre uma aba já no clique (evita o bloqueio de pop-up) com aviso de carregamento.
 * Use `.location.href` quando o link estiver pronto ou `.close()` em caso de erro.
 */
export function abrirAbaAguardando(titulo: string): Window | null {
  const aba = window.open("", "_blank");
  if (aba) {
    aba.document.title = titulo;
    aba.document.body.style.cssText =
      "font-family:system-ui,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;background:#f8fafc;color:#334155";
    aba.document.body.textContent = `${titulo}… aguarde.`;
  }
  return aba;
}
