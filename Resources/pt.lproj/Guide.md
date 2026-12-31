# Guia de uso do Leafglide

Pressione **⌘O** para abrir um ou mais arquivos. Você também pode arrastar documentos Markdown, arquivos TXT ou pastas para a janela. O Leafglide abre os originais somente para leitura.

## Navegar pelo documento

Na barra lateral, **Sumário** mostra os títulos do documento. Ao recolher uma seção, o título dela continua destacado durante a leitura das subseções. **Arquivos** mostra os documentos abertos na janela, mesmo que haja apenas um. Ao abrir uma pasta, você verá o conteúdo dela no mesmo lugar.

- **⌥⌘J** leva o foco à seção atual no sumário. Percorra os títulos com ↑ e ↓. Use ← para recolher ou subir um nível e → para expandir ou descer. Pressione Return ou Espaço para ir ao título ou Esc para voltar ao texto sem sair do lugar.
- **⌘J** abre a pesquisa no sumário. Pressione **⌘L**, digite o número da linha e pressione Return para ir até ela no código-fonte.
- **⌘[** volta à posição anterior e **⌘]** avança. Use **⌘Y** para buscar um arquivo, título ou trecho no histórico de navegação da aba.

Para comparar trechos, mantenha ⌘ pressionada ao clicar em um link interno ou para outro arquivo Markdown local. O destino abre na aba ao lado. Feche-a com **⌘W** para voltar ao trecho anterior. Links da web abrem no navegador. Clique no número de uma nota de rodapé para lê-la e clique no número da nota para voltar à referência.

## Pastas e abas

Abra uma pasta com **⇧⌘O** e pressione **⇧⌘F** para abrir a busca em nomes de arquivos e no texto, inclusive nas subpastas. As correspondências exatas aparecem primeiro. Use ↑ e ↓ para escolher e Return para abrir. Pressione Esc para fechar a busca. A lista mostra até 10.000 itens. Se faltarem alterações, clique no botão de atualização. **… → Fechar pasta** mantém as abas abertas.

A árvore oculta pastas sem arquivos Markdown visíveis. Clique em um arquivo para abri-lo em sua própria aba. Se já estiver aberto, você irá para essa aba. Uma seta indica os documentos fora da pasta.

Ao abrir vários documentos de uma vez, o último aparece primeiro e os demais são carregados ao selecionar as abas. Se você soltar várias pastas, apenas a última será aberta nessa janela.

| Ação | Atalho |
| --- | --- |
| Buscar abas por nome ou caminho | ⌘P |
| Aba anterior ou próxima | ⇧⌘[ ou ⇧⌘] |
| Buscar arquivos recentes | ⌥⌘O |
| Reabrir a última aba fechada | ⇧⌘T |
| Fechar a aba ou a janela | ⌘W ou ⇧⌘W |

O Leafglide é encerrado quando você fecha a última janela de leitura. Enquanto a janela estiver aberta e o histórico estiver ativo, você pode recuperar até dez abas fechadas. Limpar a lista de recentes também esvazia essa lista temporária.

**⌘N** Nova janela · **⌘T** Nova aba · **⇧⌘O** Abrir pasta

**Ajustes de leitura → Geral → Abrir pasta**　Sempre perguntar / Janela atual / Nova janela

## Ler e buscar

Pressione **⌘F** para buscar ou **⌘E** para procurar o texto selecionado. Use **Aa** para diferenciar maiúsculas e minúsculas. Percorra os resultados com **⌘G** e **⇧⌘G**. Use ↑ e ↓ para navegar, Return para voltar ao texto e Esc para fechar a busca.

Com uma pasta aberta, **⇧⌘F** busca nos nomes e no texto dos documentos Markdown da pasta e das subpastas. Sem uma pasta aberta, busca nos nomes e no texto dos documentos abertos em todas as janelas.

No leitor, busque “Equação” ou “diagrama” para localizar fórmulas e diagramas. A busca inclui o texto alternativo das imagens. Para procurar uma URL, uma variável ou uma marcação Markdown, mude para o código com **⌘/**. O número de resultados pode variar entre as visualizações.

Em **⌘, → Leitura**, ajuste a fonte, a altura da linha, a largura e a aparência. Use **⌘+** e **⌘−** para mudar o tamanho e **⌘0** para redefini-lo. No VoiceOver, use o rotor para percorrer títulos, links, imagens e tabelas. **Documento inteiro** permite selecionar o texto fora da tela.

## Copiar e editar

Clique duas vezes para selecionar uma palavra ou três vezes para selecionar um parágrafo. **⌘A** e **⌘C** copiam o texto de leitura. Para manter as marcações, escolha **Editar → Copiar Markdown original**.

- Em tabelas largas, role na horizontal ou pressione **⌥←** e **⌥→**. Copie uma célula ou linha pelo menu de contexto. **Copiar tabela** oferece os formatos Markdown e TSV para Excel ou Numbers.
- Clique em uma fórmula para copiar o TeX. Clique com o botão direito para ampliá-la ou ver o código. Clique em um diagrama para ampliá-lo. Se o desenho falhar, consulte o código Mermaid.
- Clique em uma imagem para abri-la, clique duas vezes para ampliar e arraste para mover. **⌘9** ajusta a imagem à janela e Esc fecha a prévia.

Pressione **⇧⌘E** para escolher um editor externo. Você pode salvar essa escolha ou mudá-la em **Ajustes de leitura → Geral**. Ao salvar o arquivo, o Leafglide tenta manter sua posição. Se houver texto selecionado, você poderá copiá-lo antes da atualização. Pressione Esc para desmarcá-lo ou escolha **Atualizar agora** para ver a nova versão. **⌥⌘R** mostra as alterações recentes e permite ir ao código afetado.

Para ler um documento que continua crescendo, pressione **⌥⌘L**. O leitor vai ao final e acompanha o novo conteúdo. Rolar para cima ou ir a outra seção pausa o acompanhamento. Pressione o atalho novamente para retomar.

## Idioma, histórico e acesso

Volte a este guia por **Ajuda → Guia de uso**. Escolha **⌘, → Geral → Idioma** para mudar o idioma do app ou seguir o do sistema.

Em **Início e histórico**, você pode restaurar janelas e abas ao iniciar, exibir a página inicial mantendo as posições ou deixar de salvar o histórico. Após confirmação, a última opção apaga a lista de recentes, as posições de leitura, as sessões e as abas fechadas. Os arquivos originais ficam intactos. Para organizar só a página inicial, **Limpar lista** mantém as posições de leitura.

O carregamento de imagens externas via HTTPS vem desativado. Ao carregá-las, o servidor recebe seu endereço de rede. Para links ou imagens locais, autorize apenas a pasta necessária. **Geral → Esquecer acessos às pastas** fecha as árvores de pastas e mantém os documentos abertos.

Em “Escolher sites…”, permita imagens só neste documento ou confie sempre em um site HTTPS. Gerencie a lista nos ajustes gerais. HTTP não tem criptografia. Autorize manualmente só para este documento.

Se mover um arquivo, escolha **Localizar…** e indique o novo local. Se a última versão legível ainda estiver visível, use **Copiar código-fonte** para recuperá-la enquanto estiver na memória. O app carrega arquivos UTF-8 grandes por partes, conforme necessário. Para documentos muito complexos, experimente dividi-los em arquivos menores.

Escolha **Salvar como…** para salvar uma cópia da última versão legível.

## Marcadores e notas

Use **⌘D** para adicionar ou remover um marcador. Selecione texto, escreva uma nota com **⇧⌘N** e salve com **↩**. Em Marcas (**⌥⌘3**), pesquise em um ou em todos os arquivos, oculte marcas ou exporte para Markdown. Caminhos, trechos e notas ficam no Mac após limpar o histórico. O original não muda. Se o texto mudar, vincule novamente as marcas sem vínculo.

**⇧↩** · Nova linha

Ao selecionar texto, use a barra de ferramentas para adicionar uma nota, copiar ou adicionar ou remover um marcador. Para ocultar a barra, desative **Mostrar barra de ferramentas ao selecionar texto** em **Ajustes de leitura**.

Clique no texto sublinhado com pontos para ler a nota. Os links abrem como de costume. Clique com o botão direito e escolha Ver nota. Após alterações em arquivos grandes, a busca por trechos movidos continua quando você para de rolar.

## Visualização Rápida no Finder

Em **Leafglide → App padrão e Visualização Rápida…**, escolha **Definir como padrão** para abrir arquivos Markdown no Leafglide. Em **Ajustes por extensão**, você pode escolher outro app para cada grupo de extensões.

O aviso na página inicial só aparece se outro app abrir arquivos `.md` por padrão. Clique em **Configurar…** no aviso da página inicial para ajustar o app padrão e a Visualização Rápida. Se você fechar o aviso, ele voltará após uma semana. Se fechar de novo, ele não aparecerá mais. Os ajustes continuam disponíveis no menu **Leafglide**.

Clique em **Ajustes da Visualização Rápida…** e ative o Leafglide em Visualização Rápida. No Finder, selecione um arquivo e pressione Espaço. A prévia segue o idioma do sistema e independe do app padrão. Se houver várias extensões compatíveis, o macOS poderá escolher outra.

A prévia mostra o código das fórmulas e diagramas e até cinco miniaturas locais. Arquivos grandes são carregados por partes. A posição da rolagem é aproximada e algumas tabelas ou blocos de código podem aparecer de outra forma. Abra o arquivo no Leafglide para ver a formatação completa.
