import { useState, useEffect } from "react";
import { BookOpen, FileText, Plus, Download, GitMerge, LucideGanttChartSquare } from "lucide-react";
import { Node, Edge } from 'reactflow';
import jsPDF from "jspdf";
import autoTable from "jspdf-autotable";
import { toPng } from "html-to-image";
import { Button } from "@/shared/components/ui/button";
import { Input } from "@/shared/components/ui/input";
import { Textarea } from "@/shared/components/ui/textarea";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/shared/components/ui/tabs";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/shared/components/ui/select";
import AppLayout from "@/shared/components/layout/AppLayout";
import FluxogramaEditor from "@/shared/components/FluxogramaEditor";
import { supabase } from "@/shared/lib/supabase/client";

export default function Processos() {
  const [modo, setModo] = useState<"lista" | "visualizar" | "editar">("lista");

  // --- estados filtro ---
  const [busca, setBusca] = useState("");
  const [documentoId, setDocumentoId] = useState<string | null>(null);
  const [filtroSetor, setFiltroSetor] = useState("todos");
  const [documentos, setDocumentos] = useState<any[]>([]);
  
  // --- estados formulario ---
  const [codigo, setCodigo] = useState("PO/TEC/00-01");
  const [titulo, setTitulo] = useState("AQUISIÇÃO DE RELATÓRIOS DE USO DE EQUIPAMENTOS DE IMPRESSÃO");
  const [tipo, setTipo] = useState("POP");
  const [centroCusto, setCentroCusto] = useState("ASSISTÊNCIA TÉCNICA");
  const [versao, setVersao] = useState("02");
  
  // As datas devem iniciar no padrão ISO para que o <Input type="date"> as reconheça
  const [dataEmissao, setDataEmissao] = useState("2026-04-09");
  const [dataRevisao, setDataRevisao] = useState("2026-07-06");
  
  const [aprovador, setAprovador] = useState("João Gaia");

  // Textos
  const [proposito, setProposito] = useState("Transformar a atividade de retirada de relatórios de uso em oportunidade estratégica de percepção do desempenho do equipamento, uso do cliente, necessidade de suprimentos, conveniência de manutenções preventivas.");
  const [escopo, setEscopo] = useState("Este Procedimento Operacional Padrão submete todo Responsável Técnico de Serviço ao Cliente, em sua completude, e também colaboradores do corpo administrativo...");
  const [objetivo, setObjetivo] = useState("1.1. Estabelecer procedimentos operacionais padronizados de retirada de Relatórios Gerais de Uso (RGU)...");
  const [funcoes, setFuncoes] = useState("2.1. Responsável Técnico de Serviço ao Cliente (RTSC): Executar as etapas.\n2.2. Supervisor Técnico (SVT): Garantir execução.");
  const [procedimentos, setProcedimentos] = useState("3.1. Coleta de Relatórios\n3.1.1. Verificar Relatório Equipamentos Contrato (RELEC).\n3.1.2. Se HOUVER bilhetagem...\n(Restante dos passos aqui...)");
  const [instrucoes, setInstrucoes] = useState("4.1. Periodicidade:\n4.1.1. Se o contrato EXIGIR planilha demonstrativa...\n4.1.2. Se NÃO EXIGIR...");
  const [referencias, setReferencias] = useState("5.1. Média Trimestral de Consumo de Suprimentos - MTCS;\n5.2. Média Trimestral de Volume - MTV;\n5.3. Relatório Equipamentos Contrato - RELEC;\n5.4. Relatório Geral de Uso - RGU.");
  const [indicadores, setIndicadores] = useState("7.1. (%) Coleta Dentro do Prazo (CDP);\n7.2. (%) Atualização de Demonstrativos (AD);\n7.3. (%) Publicação de Informações (PI).");
  const [historico, setHistorico] = useState("8.1. Emissão em 06/04/2026.\n8.2. Alteração em 09/04/2026.\n8.2.1. Reescrita do Centro de Custo.");

  const [nodes, setNodes] = useState<Node[]>([
    { id: '1', position: { x: 250, y: 50}, data: { label: 'Início do Processo'}, type: 'input' }
  ]);
  const [edges, setEdges] = useState<Edge[]>([]);
  const [fluxoImagem, setFluxoImagem] = useState<string>("");

  // ==========================================
  // AUTO-SAVE (RASCUNHO DE NAVEGAÇÃO)
  // ==========================================
  useEffect(() => {
    const rascunho = sessionStorage.getItem("processos_sgq_rascunho");
    if (rascunho) {
      try {
        const draft = JSON.parse(rascunho);
        if (draft.modo) setModo(draft.modo);
        if (draft.busca !== undefined) setBusca(draft.busca);
        if (draft.filtroSetor !== undefined) setFiltroSetor(draft.filtroSetor);
        if (draft.documentoId !== undefined) setDocumentoId(draft.documentoId);
        
        if (draft.codigo !== undefined) setCodigo(draft.codigo);
        if (draft.titulo !== undefined) setTitulo(draft.titulo);
        if (draft.tipo !== undefined) setTipo(draft.tipo);
        if (draft.centroCusto !== undefined) setCentroCusto(draft.centroCusto);
        if (draft.versao !== undefined) setVersao(draft.versao);
        if (draft.dataEmissao !== undefined) setDataEmissao(draft.dataEmissao);
        if (draft.dataRevisao !== undefined) setDataRevisao(draft.dataRevisao);
        if (draft.aprovador !== undefined) setAprovador(draft.aprovador);
        
        if (draft.proposito !== undefined) setProposito(draft.proposito);
        if (draft.escopo !== undefined) setEscopo(draft.escopo);
        if (draft.objetivo !== undefined) setObjetivo(draft.objetivo);
        if (draft.funcoes !== undefined) setFuncoes(draft.funcoes);
        if (draft.procedimentos !== undefined) setProcedimentos(draft.procedimentos);
        if (draft.instrucoes !== undefined) setInstrucoes(draft.instrucoes);
        if (draft.referencias !== undefined) setReferencias(draft.referencias);
        if (draft.indicadores !== undefined) setIndicadores(draft.indicadores);
        if (draft.historico !== undefined) setHistorico(draft.historico);
        
        if (draft.nodes !== undefined) setNodes(draft.nodes);
        if (draft.edges !== undefined) setEdges(draft.edges);
        if (draft.fluxoImagem !== undefined) setFluxoImagem(draft.fluxoImagem);
      } catch (e) {
        console.error("Erro ao carregar rascunho de processos:", e);
      }
    }
    fetchDocumentos();
  }, []);

  useEffect(() => {
    const draft = {
      modo, busca, filtroSetor, documentoId,
      codigo, titulo, tipo, centroCusto, versao, dataEmissao, dataRevisao, aprovador,
      proposito, escopo, objetivo, funcoes, procedimentos, instrucoes, referencias, indicadores, historico,
      nodes, edges, fluxoImagem
    };
    sessionStorage.setItem("processos_sgq_rascunho", JSON.stringify(draft));
  }, [
    modo, busca, filtroSetor, documentoId,
    codigo, titulo, tipo, centroCusto, versao, dataEmissao, dataRevisao, aprovador,
    proposito, escopo, objetivo, funcoes, procedimentos, instrucoes, referencias, indicadores, historico,
    nodes, edges, fluxoImagem
  ]);

  const limparFormulario = () => {
    setDocumentoId(null);
    setCodigo(""); setTitulo(""); setTipo("POP"); setCentroCusto(""); setVersao("01"); 
    setDataEmissao(""); setDataRevisao(""); setAprovador(""); setProposito(""); setEscopo(""); 
    setObjetivo(""); setFuncoes(""); setProcedimentos(""); setInstrucoes(""); setReferencias(""); 
    setIndicadores(""); setHistorico(""); setFluxoImagem("");
    setNodes([{ id: '1', position: { x: 250, y: 50 }, data: { label: 'Início do Processo' }, type: 'input' }]);
    setEdges([]);
  };

  const fetchDocumentos = async () => {
    const { data, error } = await supabase
      .from('sgq_documentos')
      .select('*')
      .order('criado_em', { ascending: false});

    if (data) setDocumentos(data);
    if (error) console.error("Erro ao buscar Documentos", error)
  };
    
  const documentosFiltrados = documentos.filter(doc => {
    const bateSetor = filtroSetor === "todos" || doc.centro_custo === filtroSetor;
    const bateBusca = doc.titulo.toLowerCase().includes(busca.toLowerCase()) ||
                      doc.codigo.toLowerCase().includes(busca.toLowerCase());
    return bateSetor && bateBusca; 
  });
  
  const abrirDocumento = (doc: any) => {
    setDocumentoId(doc.id);
    setCodigo(doc.codigo || "");
    setTitulo(doc.titulo || "");
    setTipo(doc.tipo_documento || "POP");
    setCentroCusto(doc.centro_custo || "");
    setVersao(doc.versao || "01");
    setDataEmissao(doc.data_emissao || "");
    setDataRevisao(doc.data_revisao || "");
    setAprovador(doc.aprovado_por || "");

    setProposito(doc.proposito || "");
    setEscopo(doc.escopo || "");
    setObjetivo(doc.objetivo || "");
    setFuncoes(doc.responsabilidades || "");
    setProcedimentos(doc.procedimentos || "");
    setInstrucoes(doc.instrucoes_complementares || "");
    setReferencias(doc.documentos_referencia || "");
    setIndicadores(doc.indicadores || "");
    setHistorico(doc.historico_revisoes || "");

    if (doc.fluxograma_dados) {
      setNodes(doc.fluxograma_dados.nodes || []);
      setEdges(doc.fluxograma_dados.edges || []);
    } else {
      setNodes([{ id: '1', position: { x: 250, y: 50 }, data: { label: 'Início do Processo' }, type: 'input' }]);
      setEdges([]);
    }

    setFluxoImagem(doc.fluxograma_imagem || "");

    setModo("visualizar")
  };

  // Garante que a data está no formato YYYY-MM-DD para o banco caso existam rascunhos antigos corrompidos
  const formatarParaBanco = (dataStr: string) => {
    if (!dataStr) return null;
    if (dataStr.includes("/")) {
      const parts = dataStr.split("/");
      if (parts.length === 3) return `${parts[2]}-${parts[1]}-${parts[0]}`;
    }
    return dataStr;
  };

  const salvarDocumento = async () => {
    let imgData = fluxoImagem;
    const flowElement = document.querySelector('.area-fluxograma') as HTMLElement;
    if (flowElement) {
      try {
        imgData = await toPng(flowElement, { backgroundColor: '#f8fafc' });
        setFluxoImagem(imgData);
    } catch (error) {
      console.error("Erro ao salvar fluxograma", error)
    }
  }
    const payload = {
        codigo, titulo, tipo_documento: tipo, centro_custo: centroCusto, versao, 
        data_emissao: formatarParaBanco(dataEmissao), 
        data_revisao: formatarParaBanco(dataRevisao), 
        aprovado_por: aprovador,
        proposito, escopo, objetivo, responsabilidades: funcoes, 
        procedimentos, instrucoes_complementares: instrucoes, 
        documentos_referencia: referencias, indicadores, historico_revisoes: historico,
        fluxograma_dados: { nodes, edges }, 
        fluxograma_imagem: imgData 
    };

    let erroBanco;

    if (documentoId) {
      const { error } = await supabase
        .from('sgq_documentos')
        .update(payload)
        .eq('id', documentoId);
      erroBanco = error;
    } else {
      const { error } = await supabase
        .from('sgq_documentos')
        .insert([payload]);
      erroBanco = error;
    }

    if (erroBanco) {
      alert("Erro ao salvar no banco: " + erroBanco.message);
    } else {
      alert("Documento guardado com sucesso na base de dados!");
      fetchDocumentos();
      setModo("visualizar"); 
    }
  };

  // Formata para DD/MM/YYYY no momento da impressão do PDF
  const formatarDataPDF = (dataStr: string) => {
    if (!dataStr) return "";
    if (dataStr.includes("-")) {
      const [ano, mes, dia] = dataStr.split("-");
      return `${dia}/${mes}/${ano}`;
    }
    return dataStr;
  };

  // --- pdf ---
  const exportarPDF = () => {
    const doc = new jsPDF ("p", "mm", "a4");
    const margem = 15;
    const inicioTextoY = 55; 
    let yAtual = inicioTextoY;

    const adicionarSecao = (tituloSecao: string, conteudo: string, mesmaLinha = false) => {
      if (yAtual > 265) {
        doc.addPage();
        yAtual = inicioTextoY;
      }

      const textoSeguro = conteudo ? String(conteudo) : "Não preenchido.";

      doc.setFontSize(10);

      if (mesmaLinha) {
        doc.setFont("helvetica", "bold");
        doc.text(tituloSecao, margem, yAtual);

        doc.setFont("helvetica", "normal");
        let linhas = doc.splitTextToSize(textoSeguro, 160);
        if (!Array.isArray(linhas)) linhas = [linhas];

        for (let i = 0; i < linhas.length; i++) {
          if (yAtual > 275) {
            doc.addPage();
            yAtual = inicioTextoY;
            doc.setFont("helvetica", "normal");
            doc.setFontSize(10); 
          }
          doc.text(linhas[i], margem + 20, yAtual);
          yAtual += 5;
        }
      } else {
        doc.setFont("helvetica", "bold");
        doc.text(tituloSecao, margem, yAtual);
        yAtual += 6; 

        doc.setFont("helvetica", "normal");
        
        const paragrafos = textoSeguro.split('\n');

        for (let p = 0; p < paragrafos.length; p++) {
          const paragrafo = paragrafos[p];
          if (!paragrafo.trim()) continue;

          const match = paragrafo.match(/^(\d+\.)+\s*/);
          let recuoNivel = 0;
          let textoDoNumero = "";
          let textoDoConteudo = paragrafo;

          if (match) {
            textoDoNumero = match[0]; 
            const numPontos = (textoDoNumero.match(/\./g) || []).length;
            recuoNivel = Math.max(0, numPontos - 2) * 5; 
            textoDoConteudo = paragrafo.substring(textoDoNumero.length);
          }

          const margemBaseParagrafo = margem + 5 + recuoNivel;
          const larguraNumero = textoDoNumero ? doc.getTextWidth(textoDoNumero) : 0;
          const margemLinhasSeguintes = margemBaseParagrafo + larguraNumero;
          
          const larguraDisponivel = 195 - margemLinhasSeguintes; 

          let linhas = doc.splitTextToSize(textoDoConteudo, larguraDisponivel);
          if (!Array.isArray(linhas)) linhas = [linhas];

          for (let i = 0; i < linhas.length; i++) {
            if (yAtual > 275) {
              doc.addPage();
              yAtual = inicioTextoY;
              doc.setFont("helvetica", "normal");
              doc.setFontSize(10);
            }
            
            if (i === 0) {
              doc.text(textoDoNumero + linhas[i], margemBaseParagrafo, yAtual);
            } else {
              doc.text(linhas[i], margemLinhasSeguintes, yAtual);
            }
            yAtual += 5;
          }
        }
      }
      yAtual += 4;
    };

    adicionarSecao("Propósito:", proposito, true);
    adicionarSecao("Escopo:", escopo, true);
    adicionarSecao("1. Objetivo:", objetivo);
    adicionarSecao("2. Funções e Responsabilidades:", funcoes);
    adicionarSecao("3. Procedimentos:", procedimentos);
    adicionarSecao("4. Instruções Complementares:", instrucoes);
    adicionarSecao("5. Documentos de Referência:", referencias);

    if (yAtual > 220) { doc.addPage(); yAtual = inicioTextoY; } 
    doc.setFont("helvetica", "bold");
    doc.text("6. Controle dos Registros:", margem, yAtual);
    yAtual += 6;

    autoTable(doc, {
      startY: yAtual,
      head: [['IDENTIFICAÇÃO', 'LOCAL DO ARQUIVO', 'ENDEREÇO DO ARQUIVO', 'TIPO DE ARQUIVO', 'TEMPO DE RETENÇÃO', 'DESCARTE']],
      body: [
        ['RGU', 'Servidor Local', '\\\\192.168.1.2\\Tecnica...', '.pdf', '5 anos', 'Exclusão'],
        ['MTV + MTCS', 'Servidor Local', '\\\\192.168.1.2\\Tecnica...', '.xlsx', '30 dias', 'Atualização'],
      ],
      theme: 'grid',
      headStyles: { fillColor: [240, 240, 240], textColor: [0,0,0], fontSize: 7, fontStyle: 'bold', halign: 'center' },
      styles: { fontSize: 7, cellPadding: 2, halign: 'center', valign: 'middle' },
      margin: { left: margem, right: margem }
    });
    
    yAtual = (doc as any).lastAutoTable.finalY + 10;

    adicionarSecao("7. Controles e Indicadores:", indicadores);
    adicionarSecao("8. Histórico de Revisões:", historico);

    if (fluxoImagem) {
      doc.addPage();
      yAtual = inicioTextoY;
      doc.setFont("helvetica", "bold");
      doc.setFontSize(10);
      doc.text("9. Fluxograma do Processo:", margem, yAtual);
      doc.addImage(fluxoImagem, 'PNG', margem, yAtual + 5, 180, 110);
    }

    const totalPaginas = (doc as any).internal.getNumberOfPages();

    for (let i = 1; i <= totalPaginas; i++) {
      doc.setPage(i);
      const yTop = 15;
      
      doc.rect(margem, yTop, 180, 30);

      doc.line(margem + 35, yTop, margem + 35, yTop + 30);
      doc.line(margem + 105, yTop, margem + 105, yTop + 30);
      doc.line(margem + 130, yTop, margem + 130, yTop + 30);
      doc.line(margem + 155, yTop, margem + 155, yTop + 30);

      doc.line(margem + 105, yTop + 10, margem + 180, yTop + 10);
      doc.line(margem + 105, yTop + 20, margem + 180, yTop + 20);

      const logoBase64 = "data:image/png;base64, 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"
      doc.addImage(logoBase64, 'PNG', margem + 2, yTop + 2, 31, 26);

      doc.setFont("helvetica", "bold");
      doc.setFontSize(7.5);
      doc.text("PROCEDIMENTO OPERACIONAL PADRÃO-POP", margem + 70, yTop + 6, { align: "center" });

      doc.setFontSize(10);
      const tituloQuebrado = doc.splitTextToSize(titulo.toUpperCase(), 65);
      doc.text(tituloQuebrado, margem + 70, yTop + 14, { align: "center" });

      doc.setFontSize(6);
      doc.setFont("helvetica", "normal");
      doc.text("CÓDIGO:", margem + 107, yTop + 4);
      doc.text("Data de Emissão:", margem + 132, yTop + 4);
      doc.text("Aprovado por:", margem + 157, yTop + 4);
      doc.setFontSize(7);
      doc.text(codigo, margem + 107, yTop + 8);
      doc.setFont("helvetica", "normal");
      doc.text(formatarDataPDF(dataEmissao), margem + 132, yTop + 8);
      doc.text(aprovador, margem + 157, yTop + 8);

      doc.setFontSize(6)
      doc.setFont("helvetica", "normal");
      doc.text("Centro de Custo:", margem + 107, yTop + 13);
      doc.text("Data de Revisão:", margem + 132, yTop + 13);
      doc.text("Versão:", margem + 157, yTop + 13);
      doc.setFontSize(7);
      doc.setFont("helvetica", "bold");
      const ccQuebrado = doc.splitTextToSize(centroCusto, 23);
      doc.text(ccQuebrado, margem + 107, yTop + 16.5);
      doc.setFont("helvetica", "normal");
      doc.text(formatarDataPDF(dataRevisao), margem + 132, yTop + 17);
      doc.text(versao, margem + 157, yTop + 17);

      doc.setFontSize(6);
      doc.setFont("helvetica", "normal");
      doc.text("Página:", margem + 157, yTop + 24);
      doc.setFontSize(7);
      doc.setFont("helvetica", "bold");
      doc.text(`${i}/${totalPaginas}`, margem + 157, yTop + 28);
    }

    const nomeArquivo = `${codigo}_v${versao}.pdf`;
    doc.save(nomeArquivo);
  };

  return (
    <AppLayout>
      <div className="space-y-6 max-w-6xl mx-auto">
        <div className="flex justify-between items-center">
          <div>
            <h1 className="text-2xl font-bold flex items-center gap-2">
              <BookOpen className="w-6 h-6 text-primary" />
              Gestão da Qualidade (Processos e POPs)
            </h1>
            <p className="text-slate-500">Consulta e padronização de procedimentos internos</p>
          </div>
          {modo === "lista" && (
            <Button onClick={() => { setDocumentoId(null); setModo("editar"); }} className="gap-2">
              <Plus className="w-4 h-4" /> Novo Documento
            </Button>
          )}
          {modo !== "lista" && (
            <Button variant="outline" onClick={() => setModo("lista")}>Voltar à Lista</Button>
          )}
        </div>

        {/* --- MODO LISTA --- */}
        {modo === "lista" && (
          <div className="bg-white rounded-xl border p-4 shadow-sm">
            <div className="flex gap-4 mb-6">
              <Input
              placeholder="Buscar por código ou título..."
              className="max-w-sm bg-white"
              value={busca}
              onChange={(e) => setBusca(e.target.value)}
              />
              <Select value={filtroSetor} onValueChange={setFiltroSetor}>
                <SelectTrigger className="w-[200px] bg-white"><SelectValue placeholder="Centro de Custo" /></SelectTrigger>
                <SelectContent className="bg-white z-[99999]">
                  <SelectItem value="todos">Todos os Setores</SelectItem>
                  <SelectItem value="tecnica">Assistência Técnica</SelectItem>
                  <SelectItem value="financeiro">Financeiro</SelectItem>
                </SelectContent>
              </Select>
            </div>
            
            <div className="space-y-3">
              {documentosFiltrados.length === 0 ? (
                <div className="text-center py-8 text-slate-500">Nenhum documento encontrado.</div>
              ) : (
                documentosFiltrados.map(doc => (
                  <div 
                    key={doc.id}
                    className="p-4 border rounded-lg hover:border-primary cursor-pointer transition-colors flex justify-between items-center bg-white"
                    onClick={() => abrirDocumento(doc)}
                  >
                    <div>
                      <div className="flex gap-2 items-center mb-1">
                        <span className="text-xs font-bold bg-slate-100 px-2 py-1 rounded">{doc.codigo}</span>
                        <span className="text-xs text-slate-500">v{doc.versao} • {new Date(doc.criado_em).toLocaleDateString()}</span>
                      </div>
                      <h3 className="font-semibold text-slate-800">{doc.titulo}</h3>
                      <p className="text-sm text-slate-500">{doc.centro_custo}</p>
                    </div>
                    <Button variant="ghost" size="icon"><FileText className="w-5 h-5 text-slate-400" /></Button>
                  </div>
                ))
              )}
            </div>
          </div>
        )}

        {/* --- MODO EDITAR --- */}
        {modo === "editar" && (
          <div className="bg-white rounded-xl border shadow-sm">
            <Tabs defaultValue="cabecalho" className="w-full">
              <div className="border-b px-4 py-2">
                <TabsList className="bg-slate-50">
                  <TabsTrigger value="cabecalho">Cabeçalho</TabsTrigger>
                  <TabsTrigger value="corpo">Corpo do Documento</TabsTrigger>
                  <TabsTrigger value="controles">Controles e Histórico</TabsTrigger>
                  <TabsTrigger value="fluxograma" className="gap-2"><GitMerge className="w-4 h-4"/> Fluxograma</TabsTrigger>
                </TabsList>
              </div>

              <div className="p-6">
                <TabsContent value="cabecalho" className="space-y-4">
                  <div className="grid grid-cols-4 gap-4">
                    <div>
                      <label className="text-sm font-medium">Código</label>
                      <Input className="bg-white" value={codigo} onChange={e => setCodigo(e.target.value)} />
                    </div>
                    <div className="col-span-3">
                      <label className="text-sm font-medium">Título do Documento</label>
                      <Input className="bg-white" value={titulo} onChange={e => setTitulo(e.target.value)} />
                    </div>
                    <div>
                      <label className="text-sm font-medium">Centro de Custo</label>
                      <Input className="bg-white" value={centroCusto} onChange={e => setCentroCusto(e.target.value)} />
                    </div>
                    <div>
                      <label className="text-sm font-medium">Versão</label>
                      <Input className="bg-white" value={versao} onChange={e => setVersao(e.target.value)} />
                    </div>
                    <div>
                      <label className="text-sm font-medium">Data Emissão</label>
                      <Input type="date" className="bg-white" value={dataEmissao} onChange={e => setDataEmissao(e.target.value)} />
                    </div>
                    <div>
                      <label className="text-sm font-medium">Data Revisão</label>
                      <Input type="date" className="bg-white" value={dataRevisao} onChange={e => setDataRevisao(e.target.value)} />
                    </div>
                  </div>
                  <div>
                    <label className="text-sm font-medium">Propósito</label>
                    <Textarea className="bg-white" value={proposito} onChange={e => setProposito(e.target.value)} rows={3} />
                  </div>
                  <div>
                    <label className="text-sm font-medium">Escopo</label>
                    <Textarea className="bg-white" value={escopo} onChange={e => setEscopo(e.target.value)} rows={2} />
                  </div>
                </TabsContent>

                <TabsContent value="corpo" className="space-y-4">
                   <label className="text-sm font-medium">1. Objetivo</label>
                   <Textarea value={objetivo} onChange={e => setObjetivo(e.target.value)} rows={3} className="font-mono text-sm bg-white" />
                   
                   <label className="text-sm font-medium mt-4">2. Funções e Responsabilidades</label>
                   <Textarea value={funcoes} onChange={e => setFuncoes(e.target.value)} rows={3} className="font-mono text-sm bg-white" />

                   <label className="text-sm font-medium mt-4">3. Procedimentos (Detalhamento)</label>
                   <Textarea value={procedimentos} onChange={e => setProcedimentos(e.target.value)} rows={10} className="font-mono text-sm bg-white" />

                    <label className="text-sm font-medium">4. Instruções Complementares</label>
                   <Textarea value={instrucoes} onChange={e => setInstrucoes(e.target.value)} rows={2} className="font-mono text-sm bg-white" />

                   <label className="text-sm font-medium">5. Documentos de Referência</label>
                   <Textarea value={referencias} onChange={e => setReferencias(e.target.value)} rows={3} className="font-mono text-sm bg-white" />

                   <label className="text-sm font-medium">7. Controles e Indicadores</label>
                   <Textarea value={indicadores} onChange={e => setIndicadores(e.target.value)} rows={3} className="font-mono text-sm bg-white" />
                </TabsContent>

                <TabsContent value="controles" className="space-y-4">
                   <label className="text-sm font-medium">8. Histórico de Revisões</label>
                   <Textarea value={historico} onChange={e => setHistorico(e.target.value)} rows={5} className="font-mono text-sm bg-white" />
                </TabsContent>

                <TabsContent value="fluxograma" className="space-y-4 pt-4">
                   <div className="flex justify-between items-center mb-2">
                     <h3 className="text-lg font-medium">Mapeamento Visual do Processo</h3>
                     <p className="text-sm text-slate-500">Arraste as caixas, conecte os pontos e desenhe o fluxo.</p>
                   </div>
                   <FluxogramaEditor nodes={nodes} setNodes={setNodes} edges={edges} setEdges={setEdges} />
                </TabsContent>

                <div className="mt-8 flex justify-end gap-2 pt-4 border-t">
                  <Button variant="outline" onClick={limparFormulario}>Cancelar</Button>
                  <Button onClick={salvarDocumento}>Guardar Documento</Button>
                </div>
              </div>
            </Tabs>
          </div>
        )}

        {/* --- visualiz --- */}
        {modo === "visualizar" && (
           <div className="bg-white rounded-xl border p-8 shadow-sm max-w-4xl mx-auto">
              <div className="flex justify-end mb-4 gap-2 border-b pb-4">
                 <Button className="gap-2 bg-slate-900 hover:bg-slate-800 text-white" onClick={exportarPDF}>
                   <Download className="w-4 h-4"/> Baixar PDF Oficial (Padrão ISO)
                 </Button>
                 <Button variant="outline" onClick={() => setModo("editar")}>Editar Documento</Button>
              </div>
              
              <div className="text-center py-12 text-slate-500">
                 <FileText className="w-16 h-16 mx-auto text-slate-300 mb-4" />
                 <p>O documento está pronto para ser gerado.</p>
                 <p className="text-sm mt-2">Clique no botão acima para compilar e baixar o PDF oficial com o cabeçalho V02.</p>
              </div>
           </div>
        )}
      </div>
    </AppLayout>
  );
}