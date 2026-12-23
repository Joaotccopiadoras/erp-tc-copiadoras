import { useState } from "react";
import AppLayout from "@/shared/components/layout/AppLayout";
import { CatalogoProdutos } from "@/widgets/catalogo-produtos";
import { ProdutoFicha } from "@/widgets/produto-ficha";

type Tela = { modo: "lista" } | { modo: "ficha"; produtoId: string | null };

/** Logística: catálogo (15 por página) e ficha do produto em abas. */
export default function LogisticaPage() {
  const [tela, setTela] = useState<Tela>({ modo: "lista" });

  return (
    <AppLayout>
      <div className="space-y-6 max-w-[1400px] mx-auto mb-12">
        {tela.modo === "lista" ? (
          <CatalogoProdutos
            onNovo={() => setTela({ modo: "ficha", produtoId: null })}
            onEditar={(p) => setTela({ modo: "ficha", produtoId: p.id })}
          />
        ) : (
          <ProdutoFicha
            produtoId={tela.produtoId}
            onVoltar={() => setTela({ modo: "lista" })}
            onCriado={(id) => setTela({ modo: "ficha", produtoId: id })}
          />
        )}
      </div>
    </AppLayout>
  );
}
