# Leafglide

Leia Markdown no Mac e pressione Espaço para ver uma prévia no Finder.

[Site oficial](https://leafglide.app/pt/) · [Baixar para macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Guia de uso](../Resources/pt.lproj/Guide.md) · [Outros idiomas](../README.md#languages)

## Instalação

O Leafglide é um leitor de Markdown nativo para macOS 14 ou posterior. Abra arquivos locais somente para leitura, sem criar conta nem importar documentos. O mesmo instalador funciona em Macs com chip da Apple ou processador Intel.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Abra o DMG, arraste o Leafglide para Aplicativos e abra o app uma vez nessa pasta.

Em **Leafglide → App padrão e Visualização Rápida…**, escolha o app que abre os arquivos com dois cliques e configure separadamente a extensão de prévia do Finder.

## Leitura e busca

| Ação | Atalho |
| --- | --- |
| Abrir arquivos | `⌘O` |
| Explorar uma pasta | `⇧⌘O` |
| Buscar nos nomes e no conteúdo dos arquivos da pasta | `⇧⌘F` |

![Notas de astronomia no Leafglide com sumário, tabela e código Swift](reading.png)

[notas da imagem](山间观星笔记.md)

Alterne entre o texto formatado e o código original com `⌘/`. Consulte notas de rodapé, fórmulas e diagramas Mermaid. Role tabelas largas na horizontal e copie uma célula ou a tabela inteira.

Abra o arquivo no seu editor com `⇧⌘E`. Ao salvar, o Leafglide atualiza o documento e tenta manter a posição de leitura. Você pode limpar o histórico local nos ajustes.

Para mudar o idioma, pressione `⌘,` e escolha **Geral → Idioma**. O guia fica em **Ajuda → Guia de uso**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** O app carrega arquivos UTF-8 grandes por partes, conforme necessário. Documentos com muitas linhas ou níveis de aninhamento podem exceder os limites de leitura. A Visualização Rápida carrega arquivos grandes sob demanda, estima a posição da rolagem e renderiza fórmulas e diagramas Mermaid sempre que possível. A formatação de tabelas e blocos de código pode variar entre trechos.

## Homebrew · Atualizar

- **Atualizar** · `brew update` → `brew upgrade --cask leafglide`
- **Gerenciar com o Homebrew uma cópia idêntica instalada pelo DMG** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Compilar a partir do código-fonte

Instale o Xcode completo, Node.js, npm e Python 3. A primeira compilação baixa as dependências do [Swift](../Package.resolved) e do [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Suporte e licença

Ao [relatar um problema](https://github.com/haoqiangyu/Leafglide/issues), informe a versão do macOS, o processador e os passos para reproduzi-lo. Remova dados privados dos exemplos.

O Leafglide é distribuído sob a [GNU GPL v3.0 exclusivamente](../LICENSE). Consulte os [termos de licença](../COPYING.md) e as [licenças dos componentes e fontes](../Resources/ThirdParty.json).
