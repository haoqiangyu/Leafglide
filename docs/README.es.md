# Leafglide

Lee Markdown en tu Mac y pulsa la barra espaciadora para previsualizarlo en el Finder.

[Sitio web](https://leafglide.app/es/) · [Descargar para macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Guía de uso](../Resources/es.lproj/Guide.md) · [Otros idiomas](../README.md#languages)

## Instalación

Leafglide es un lector nativo de Markdown para macOS 14 o posterior. Abre archivos locales en modo de solo lectura, sin cuentas ni importaciones. El mismo instalador funciona en Mac con chip de Apple o procesador Intel.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Abre el DMG, arrastra Leafglide a Aplicaciones y ábrelo desde allí una vez.

En **Leafglide → App predeterminada y Vista rápida…**, configura por separado la app que abre los archivos con un doble clic y la extensión de vista previa del Finder.

## Lectura y búsqueda

| Acción | Atajo |
| --- | --- |
| Abrir archivos | `⌘O` |
| Explorar una carpeta | `⇧⌘O` |
| Buscar por nombre y contenido en toda la carpeta | `⇧⌘F` |

![Notas de astronomía en Leafglide con índice, tabla y código Swift](reading.png)

[notas de la imagen](山间观星笔记.md)

Alterna entre el texto y el código original con `⌘/`. Consulta notas al pie, fórmulas y diagramas Mermaid. Desplázate por tablas anchas y copia celdas o tablas enteras.

Abre el archivo en tu editor con `⇧⌘E`. Al guardar, Leafglide actualiza el documento e intenta conservar tu posición. Puedes borrar el historial local desde los ajustes.

Para cambiar el idioma, pulsa `⌘,` y elige **General → Idioma**. La guía está siempre en **Ayuda → Guía de uso**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** La app carga los archivos UTF-8 grandes por secciones según se necesitan. Los documentos con demasiadas líneas o niveles de anidamiento pueden superar los límites de lectura. Vista rápida carga los archivos grandes por partes, estima la posición de desplazamiento y renderiza fórmulas y diagramas Mermaid cuando es posible. La presentación de tablas y bloques de código puede variar entre partes.

## Homebrew · Actualizar

- **Actualizar** · `brew update` → `brew upgrade --cask leafglide`
- **Gestionar con Homebrew una copia idéntica instalada desde el DMG** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Compilar desde el código fuente

Necesitas Xcode completo, Node.js, npm y Python 3. La primera compilación descarga las dependencias de [Swift](../Package.resolved) y [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Ayuda y licencia

Para [informar de un problema](https://github.com/haoqiangyu/Leafglide/issues), indica la versión de macOS, el procesador y los pasos para reproducirlo. Si incluyes un ejemplo, elimina los datos privados.

Leafglide se distribuye bajo [GNU GPL v3.0 únicamente](../LICENSE). Consulta los [detalles de la licencia](../COPYING.md) y las [licencias de componentes y fuentes](../Resources/ThirdParty.json).
