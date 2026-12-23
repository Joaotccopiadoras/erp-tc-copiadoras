import { Input } from "@/shared/components/ui/input";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import { TIPOS_EQUIPAMENTO } from "@/entities/produto";
import type { ProdutoFormularioState } from "../model/useProdutoFormulario";
import { Campo } from "./Campo";

const NENHUM = "__nenhum__";

/** Especificações de máquina (log_produtos_maquinas), só para tipo MAQUINA. */
export function AbaMaquina({ estado }: { estado: ProdutoFormularioState }) {
  const { form, setMaquina } = estado;
  const m = form.maquina;
  return (
    <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
      <Campo rotulo="Tipo de equipamento">
        <Select value={m.tipo_equipamento || NENHUM} onValueChange={(v) => setMaquina({ tipo_equipamento: v === NENHUM ? "" : v })}>
          <SelectTrigger>
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value={NENHUM}>Não definido</SelectItem>
            {TIPOS_EQUIPAMENTO.map((t) => (
              <SelectItem key={t.valor} value={t.valor}>
                {t.rotulo}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
      </Campo>
      <Campo rotulo="Cor / mono">
        <Select value={m.cor_mono || NENHUM} onValueChange={(v) => setMaquina({ cor_mono: v === NENHUM ? "" : (v as "COR" | "MONO") })}>
          <SelectTrigger>
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value={NENHUM}>Não definido</SelectItem>
            <SelectItem value="COR">Colorida</SelectItem>
            <SelectItem value="MONO">Monocromática</SelectItem>
          </SelectContent>
        </Select>
      </Campo>
      <Campo rotulo="Velocidade (ppm)" htmlFor="maq-ppm">
        <Input id="maq-ppm" inputMode="numeric" value={m.velocidade_ppm} onChange={(e) => setMaquina({ velocidade_ppm: e.target.value })} placeholder="Ex.: 45" />
      </Campo>
      <Campo rotulo="Ano de lançamento" htmlFor="maq-ano">
        <Input id="maq-ano" inputMode="numeric" maxLength={4} value={m.ano_lancamento} onChange={(e) => setMaquina({ ano_lancamento: e.target.value })} placeholder="Ex.: 2019" />
      </Campo>
      <Campo rotulo="Tamanho máximo de mídia" htmlFor="maq-midia">
        <Input id="maq-midia" maxLength={40} value={m.tamanho_max_midia} onChange={(e) => setMaquina({ tamanho_max_midia: e.target.value })} placeholder="Ex.: A3" />
      </Campo>
    </div>
  );
}
