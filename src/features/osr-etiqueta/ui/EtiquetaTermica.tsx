import { createPortal } from "react-dom";
import { QRCodeSVG } from "qrcode.react";
import { formatarData } from "@/shared/lib/format";
import { urlFichaAtivo } from "@/entities/osr";

/** Largura x altura da etiqueta térmica (mm). */
const ETIQUETA_MM = { largura: 50, altura: 30 } as const;

const CSS = `
@media screen { .osr-etiqueta-print { display: none !important; } }
@media print {
  @page { size: ${ETIQUETA_MM.largura}mm ${ETIQUETA_MM.altura}mm; margin: 0; }
  html, body { margin: 0 !important; padding: 0 !important; background: #fff !important; }
  body > *:not(.osr-etiqueta-print) { display: none !important; }
  .osr-etiqueta-print {
    display: flex !important; flex-direction: column; justify-content: space-between;
    box-sizing: border-box; width: ${ETIQUETA_MM.largura}mm; height: ${ETIQUETA_MM.altura}mm;
    padding: 1.5mm 2mm; overflow: hidden; color: #000; font-family: Arial, Helvetica, sans-serif;
    -webkit-print-color-adjust: exact; print-color-adjust: exact;
  }
  .osr-etiqueta-topo { display: flex; gap: 1.5mm; min-height: 0; }
  .osr-etiqueta-texto { display: flex; flex-direction: column; justify-content: space-between; min-width: 0; flex: 1; }
  .osr-etiqueta-desc { font-size: 6.5pt; font-weight: 700; line-height: 1.15; overflow: hidden;
    display: -webkit-box; -webkit-line-clamp: 4; -webkit-box-orient: vertical; word-break: break-word; }
  .osr-etiqueta-data { font-size: 6pt; }
  .osr-etiqueta-ns { font-family: "Courier New", monospace; font-size: 8.5pt; font-weight: 700;
    letter-spacing: 0.2mm; text-align: center; white-space: nowrap; }
}
`;

interface Props {
  numeroSerie: string;
  descricao: string;
  data?: Date;
}

/** Etiqueta térmica 50x30 mm: QR da ficha do ativo, descrição curta, data e nº de série. Só aparece na impressão. */
export function EtiquetaTermica({ numeroSerie, descricao, data = new Date() }: Props) {
  const ns = numeroSerie.trim();
  return createPortal(
    <div className="osr-etiqueta-print" aria-hidden="true">
      <style>{CSS}</style>
      <div className="osr-etiqueta-topo">
        <QRCodeSVG value={urlFichaAtivo(ns)} size={256} level="M" marginSize={0} style={{ width: "21mm", height: "21mm", flexShrink: 0 }} />
        <div className="osr-etiqueta-texto">
          <span className="osr-etiqueta-desc">{descricao}</span>
          <span className="osr-etiqueta-data">{formatarData(data)}</span>
        </div>
      </div>
      <div className="osr-etiqueta-ns">{ns}</div>
    </div>,
    document.body,
  );
}
