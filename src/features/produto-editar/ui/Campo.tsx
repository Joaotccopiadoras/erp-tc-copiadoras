import type { ReactNode } from "react";
import { Label } from "@/shared/components/ui/label";

/** Rótulo + controle + dica, no padrão da ficha. */
export function Campo({ rotulo, htmlFor, dica, children, className = "" }: { rotulo: string; htmlFor?: string; dica?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <div className={`space-y-1.5 min-w-0 ${className}`}>
      <Label htmlFor={htmlFor} className="text-xs font-semibold text-slate-600">
        {rotulo}
      </Label>
      {children}
      {dica && <p className="text-[11px] text-slate-500">{dica}</p>}
    </div>
  );
}
