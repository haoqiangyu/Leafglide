<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Leia Markdown no Mac e pressione Espaço para ver uma prévia no Finder.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Baixar para macOS</strong></a> ·
  <a href="../Resources/pt.lproj/Guide.md">Guia de uso</a> ·
  <a href="../README.md">Outros idiomas</a>
</p>

![Notas de astronomia no Leafglide com sumário, tabela e código Swift](reading.png)

O Leafglide é um leitor de Markdown nativo para macOS 14 ou posterior. Abra arquivos locais somente para leitura, sem criar conta nem importar documentos. O mesmo instalador funciona em Macs com chip da Apple ou processador Intel.

## Primeiros passos

1. Abra o DMG, arraste o Leafglide para Aplicativos e abra o app uma vez nessa pasta.
2. Pressione **⌘O** para abrir arquivos ou **⇧⌘O** para explorar uma pasta. Experimente as [notas da imagem](山间观星笔记.md).
3. Para mudar o idioma, pressione **⌘,** e escolha **Geral → Idioma**. O guia fica em **Ajuda → Guia de uso**.
4. Em **Leafglide → App padrão e Visualização Rápida…**, escolha o app que abre os arquivos com dois cliques e configure separadamente a extensão de prévia do Finder.

## Leitura e busca

- Vá até uma seção pelo sumário, busque com **⌘F** e volte com **⌘[**. Sem uma pasta aberta, **Arquivos** mostra os documentos da janela. Ao fechar o último documento, o Leafglide é encerrado.
- Alterne entre o texto formatado e o código original com **⌘/**. Consulte notas de rodapé, fórmulas e diagramas Mermaid. Role tabelas largas na horizontal e copie uma célula ou a tabela inteira.
- Abra o arquivo no seu editor com **⇧⌘E**. Ao salvar, o Leafglide atualiza o documento e tenta manter a posição de leitura. Você pode limpar o histórico local nos ajustes.

O app aceita arquivos UTF-8 de até 32 MiB. Documentos com muitas linhas ou níveis de aninhamento podem exceder os limites de leitura. A Visualização Rápida carrega arquivos grandes sob demanda, estima a posição da rolagem e exibe o código de fórmulas e diagramas. A formatação de tabelas e blocos de código pode variar entre trechos.

## Compilar a partir do código-fonte

Instale o Xcode completo, Node.js, npm e Python 3. A primeira compilação baixa as dependências do [Swift](../Package.resolved) e do [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

O script gera um app com assinatura local para seu Mac. Para compilar para as duas arquiteturas, use `LEAF_UNIVERSAL=1 Scripts/build.sh`. Verifique o pacote com `python3 -B Scripts/verify_bundle.py dist/Leafglide.app` e execute os testes com `Scripts/test.sh`.

## Suporte e licença

Ao [relatar um problema](https://github.com/haoqiangyu/Leafglide/issues), informe a versão do macOS, o processador e os passos para reproduzi-lo. Remova dados privados dos exemplos.

O Leafglide é distribuído sob a [GNU GPL v3.0 exclusivamente](../LICENSE). Consulte os [termos de licença](../COPYING.md) e as [licenças dos componentes e fontes](../Resources/ThirdParty.json).
