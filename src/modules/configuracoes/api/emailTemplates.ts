import { db } from "@/shared/lib/supabase/db";

/** Modelo de e-mail da empresa para um evento (sistema_email_templates). */
export interface ModeloEmail {
  id: string;
  evento: string;
  assunto_template: string;
  corpo_template: string;
  atualizado_em: string;
  atualizado_por: string | null;
}

export interface TextoEmailPadrao {
  assunto: string;
  corpo: string;
}

/** Modelo salvo pela empresa (RLS: só a empresa do usuário); null = usa o padrão. */
export async function buscarModeloEmail(evento: string): Promise<ModeloEmail | null> {
  const { data, error } = await db.from("sistema_email_templates").select("*").eq("evento", evento).maybeSingle();
  if (error) throw error;
  return (data as ModeloEmail | null) ?? null;
}

/** Texto padrão do evento, definido no banco (fn_email_template_padrao). */
export async function buscarModeloEmailPadrao(evento: string): Promise<TextoEmailPadrao | null> {
  const { data, error } = await db.rpc("fn_email_template_padrao", { p_evento: evento });
  if (error) throw error;
  return (data as TextoEmailPadrao | null) ?? null;
}

/** Cria ou atualiza o modelo da empresa (somente administrador, pela RLS). */
export async function salvarModeloEmail(evento: string, assunto: string, corpo: string): Promise<void> {
  const { error } = await db
    .from("sistema_email_templates")
    .upsert({ evento, assunto_template: assunto, corpo_template: corpo }, { onConflict: "tenant_id,evento" });
  if (error) throw error;
}

/** Apaga o modelo da empresa: o evento volta a usar o texto padrão. */
export async function removerModeloEmail(evento: string): Promise<void> {
  const { error } = await db.from("sistema_email_templates").delete().eq("evento", evento);
  if (error) throw error;
}
