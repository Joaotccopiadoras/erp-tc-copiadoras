import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import AppLayout from "@/shared/components/layout/AppLayout";
import { toast } from "@/shared/hooks/use-toast";
import { db, mensagemErro } from "@/shared/lib/supabase/db";
import type { ProdutoCatalogo } from "@/entities/produto";
import { CatalogoProdutos } from "@/widgets/catalogo-produtos";

// Formulário legado: será substituído pela ficha em abas na Etapa 3C.
import FormProduto from "../components/FormProdutos";

export default function Logistica() {
  const qc = useQueryClient();
  const [modo, setModo] = useState<"lista" | "editar">("lista");
  // Linha completa de log_produtos que o formulário legado espera
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const [produtoAlvo, setProdutoAlvo] = useState<any | null>(null);

  const handleNovo = () => {
    setProdutoAlvo(null);
    setModo("editar");
  };

  const handleEditar = async (prod: ProdutoCatalogo) => {
    const { data, error } = await db.from("log_produtos").select("*").eq("id", prod.id).single();
    if (error) {
      toast({ title: "Não foi possível abrir o produto", description: mensagemErro(error), variant: "destructive" });
      return;
    }
    setProdutoAlvo(data);
    setModo("editar");
  };

  const handleVoltar = () => {
    setProdutoAlvo(null);
    setModo("lista");
    qc.invalidateQueries({ queryKey: ["produtos"] });
  };

  return (
    <AppLayout>
      <div className="space-y-6 max-w-[1400px] mx-auto mb-12">
        {modo === "lista" ? (
          <CatalogoProdutos onNovo={handleNovo} onEditar={handleEditar} />
        ) : (
          <FormProduto produtoInicial={produtoAlvo} onVoltar={handleVoltar} />
        )}
      </div>
    </AppLayout>
  );
}
