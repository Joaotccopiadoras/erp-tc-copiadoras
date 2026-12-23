import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/shared/contexts/AuthContext";
import { usuarioEhAdmin } from "../api/fichaApi";

/** Quem pode excluir um registro de autoria (RLS: autor ou administrador). */
export function usePermissaoAutor() {
  const { user } = useAuth();
  const admin = useQuery({ queryKey: ["sessao", "admin"], queryFn: usuarioEhAdmin, staleTime: 5 * 60 * 1000 });
  const ehAutor = (criadoPor: string | null) => !!user && criadoPor === user.id;
  return {
    ehAutor,
    podeExcluir: (criadoPor: string | null) => ehAutor(criadoPor) || admin.data === true,
    autor: (criadoPor: string | null) => (ehAutor(criadoPor) ? "Você" : "Equipe"),
  };
}
