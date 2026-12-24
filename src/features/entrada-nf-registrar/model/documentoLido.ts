/** Dados de uma NF lidos do XML (local) ou do PDF/imagem (IA), já normalizados. */
export interface DocumentoLido {
  origem: "XML" | "IA";
  numero: string;
  chave: string | null;
  /** AAAA-MM-DD */
  data_emissao: string | null;
  cfop: string | null;
  emitente: { documento: string | null; nome: string | null; fantasia: string | null };
  transportadora: { documento: string | null; nome: string | null } | null;
  modFrete: string | null;
  valores: { frete: number; icms: number; icms_st: number; ipi: number; pis: number; cofins: number; outros: number };
  parcelas: { numero: string; vencimento: string; valor: number }[];
  itens: { codigo: string | null; ean: string | null; descricao: string; unidade: string | null; quantidade: number; valor_unitario: number }[];
}

const numero = (v: string | null | undefined) => {
  const n = parseFloat(String(v ?? "").replace(",", "."));
  return Number.isFinite(n) ? n : 0;
};

/** DD/MM/AAAA, AAAA-MM-DD ou ISO com hora -> AAAA-MM-DD. */
export function normalizarData(v: unknown): string | null {
  const s = String(v ?? "").trim();
  if (!s) return null;
  const br = /^(\d{2})\/(\d{2})\/(\d{4})/.exec(s);
  if (br) return `${br[3]}-${br[2]}-${br[1]}`;
  const iso = /^(\d{4})-(\d{2})-(\d{2})/.exec(s);
  return iso ? `${iso[1]}-${iso[2]}-${iso[3]}` : null;
}

/**
 * Leitor de XML de NF-e (modelo 55, nfeProc ou NFe), sem depender de serviço
 * externo: emitente, chave, totais, transporte, duplicatas e itens.
 * Custo do item = (vProd - vDesc) / qCom.
 */
export function lerXmlNfe(texto: string): DocumentoLido {
  const xml = new DOMParser().parseFromString(texto, "application/xml");
  if (xml.getElementsByTagName("parsererror").length) throw new Error("O arquivo não é um XML válido.");
  const todos = (raiz: Element | Document, tag: string) => Array.from(raiz.getElementsByTagNameNS("*", tag));
  const um = (raiz: Element | Document, tag: string) => todos(raiz, tag)[0] ?? null;
  const txt = (raiz: Element | Document | null, tag: string) => (raiz ? um(raiz, tag)?.textContent?.trim() || null : null);

  const inf = um(xml, "infNFe");
  if (!inf) throw new Error("XML sem a tag infNFe: não parece uma NF-e.");
  const ide = um(inf, "ide");
  const emit = um(inf, "emit");
  const transp = um(inf, "transp");
  const transporta = transp ? um(transp, "transporta") : null;
  const tot = um(inf, "ICMSTot");

  const chave = txt(xml, "chNFe") || inf.getAttribute("Id")?.replace(/^NFe/, "") || null;
  const dets = todos(inf, "det");

  return {
    origem: "XML",
    numero: txt(ide, "nNF") ?? "",
    chave: chave && /^\d{44}$/.test(chave) ? chave : null,
    data_emissao: normalizarData(txt(ide, "dhEmi") || txt(ide, "dEmi")),
    cfop: dets.length ? txt(dets[0], "CFOP") : null,
    emitente: {
      documento: txt(emit, "CNPJ") || txt(emit, "CPF"),
      nome: txt(emit, "xNome"),
      fantasia: txt(emit, "xFant"),
    },
    transportadora: transporta
      ? { documento: txt(transporta, "CNPJ") || txt(transporta, "CPF"), nome: txt(transporta, "xNome") }
      : null,
    modFrete: txt(transp, "modFrete"),
    valores: {
      frete: numero(txt(tot, "vFrete")),
      icms: numero(txt(tot, "vICMS")),
      icms_st: numero(txt(tot, "vST")),
      ipi: numero(txt(tot, "vIPI")),
      pis: numero(txt(tot, "vPIS")),
      cofins: numero(txt(tot, "vCOFINS")),
      outros: numero(txt(tot, "vOutro")),
    },
    parcelas: todos(inf, "dup").map((d, i) => ({
      numero: txt(d, "nDup") ?? String(i + 1),
      vencimento: normalizarData(txt(d, "dVenc")) ?? "",
      valor: numero(txt(d, "vDup")),
    })),
    itens: dets.map((d) => {
      const prod = um(d, "prod");
      const q = numero(txt(prod, "qCom"));
      const vProd = numero(txt(prod, "vProd"));
      const vDesc = numero(txt(prod, "vDesc"));
      const ean = txt(prod, "cEAN");
      return {
        codigo: txt(prod, "cProd"),
        ean: ean && /^\d{8,14}$/.test(ean) ? ean : null,
        descricao: txt(prod, "xProd") ?? "Item sem descrição",
        unidade: txt(prod, "uCom"),
        quantidade: q,
        valor_unitario: q > 0 ? (vProd - vDesc) / q : numero(txt(prod, "vUnCom")),
      };
    }),
  };
}

/** Normaliza o JSON da leitura por IA (n8n vision-docs), que varia de formato. */
export function documentoDaIa(d: Record<string, unknown>): DocumentoLido {
  const s = (v: unknown) => (v === null || v === undefined || v === "" ? null : String(v));
  const parcelas = (Array.isArray(d.faturas) ? d.faturas : Array.isArray(d.parcelas) ? d.parcelas : []) as Record<string, unknown>[];
  const itens = (Array.isArray(d.itens) ? d.itens : []) as Record<string, unknown>[];
  return {
    origem: "IA",
    numero: s(d.numero_nf ?? d.numero_do_pedido ?? d.numero) ?? "",
    chave: s(d.chave_acesso)?.replace(/\D/g, "") || null,
    data_emissao: normalizarData(d.data_emissao ?? d.data),
    cfop: s(d.cfop),
    emitente: { documento: s(d.cnpj), nome: s(d.fornecedor ?? d.loja ?? d.vendedor), fantasia: null },
    transportadora: null,
    modFrete: null,
    valores: {
      frete: numero(s(d.valor_frete)),
      icms: numero(s(d.valor_icms)),
      icms_st: numero(s(d.valor_icms_st)),
      ipi: numero(s(d.valor_ipi)),
      pis: numero(s(d.valor_pis)),
      cofins: numero(s(d.valor_cofins)),
      outros: numero(s(d.valor_outros)),
    },
    parcelas: parcelas.map((p, i) => ({
      numero: s(p.numero) ?? String(i + 1),
      vencimento: normalizarData(p.vencimento ?? p.data_vencimento) ?? "",
      valor: numero(s(p.valor)),
    })),
    itens: itens.map((i) => ({
      codigo: s(i.sku ?? i.codigo),
      ean: null,
      descricao: s(i.nome ?? i.descricao) ?? "Item sem descrição",
      unidade: s(i.unidade),
      quantidade: numero(s(i.quantidade)),
      valor_unitario: numero(s(i.valor_unitario ?? i.preco)),
    })),
  };
}
