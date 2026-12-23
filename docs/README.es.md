<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Lee Markdown en tu Mac y pulsa la barra espaciadora para previsualizarlo en el Finder.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Descargar para macOS</strong></a> ·
  <a href="../Resources/es.lproj/Guide.md">Guía de uso</a> ·
  <a href="../README.md">Otros idiomas</a>
</p>

![Notas de astronomía en Leafglide con índice, tabla y código Swift](reading.png)

Leafglide es un lector nativo de Markdown para macOS 14 o posterior. Abre archivos locales en modo de solo lectura, sin cuentas ni importaciones. El mismo instalador funciona en Mac con chip de Apple o procesador Intel.

## Primeros pasos

1. Abre el DMG, arrastra Leafglide a Aplicaciones y ábrelo desde allí una vez.
2. Pulsa **⌘O** para abrir archivos o **⇧⌘O** para explorar una carpeta. Prueba las [notas de la imagen](山间观星笔记.md).
3. Para cambiar el idioma, pulsa **⌘,** y elige **General → Idioma**. La guía está siempre en **Ayuda → Guía de uso**.
4. En **Leafglide → App predeterminada y Vista rápida…**, configura por separado la app que abre los archivos con un doble clic y la extensión de vista previa del Finder.

## Lectura y búsqueda

- Salta a una sección desde el índice, busca con **⌘F** y vuelve con **⌘[**. Sin una carpeta abierta, **Archivos** muestra los documentos de la ventana. Al cerrar el último documento, Leafglide se cierra.
- Alterna entre el texto y el código original con **⌘/**. Consulta notas al pie, fórmulas y diagramas Mermaid. Desplázate por tablas anchas y copia celdas o tablas enteras.
- Abre el archivo en tu editor con **⇧⌘E**. Al guardar, Leafglide actualiza el documento e intenta conservar tu posición. Puedes borrar el historial local desde los ajustes.

La app admite archivos UTF-8 de hasta 32 MiB. Los documentos con demasiadas líneas o niveles de anidamiento pueden superar los límites de lectura. Vista rápida carga los archivos grandes por partes, estima la posición de desplazamiento y muestra el código de fórmulas y diagramas. La presentación de tablas y bloques de código puede variar entre partes.

## Compilar desde el código fuente

Necesitas Xcode completo, Node.js, npm y Python 3. La primera compilación descarga las dependencias de [Swift](../Package.resolved) y [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

El script genera una app con firma local para tu Mac. Para compilar para ambas arquitecturas, usa `LEAF_UNIVERSAL=1 Scripts/build.sh`. Comprueba el paquete con `python3 -B Scripts/verify_bundle.py dist/Leafglide.app` y ejecuta las pruebas con `Scripts/test.sh`.

## Ayuda y licencia

Para [informar de un problema](https://github.com/haoqiangyu/Leafglide/issues), indica la versión de macOS, el procesador y los pasos para reproducirlo. Si incluyes un ejemplo, elimina los datos privados.

Leafglide se distribuye bajo [GNU GPL v3.0 únicamente](../LICENSE). Consulta los [detalles de la licencia](../COPYING.md) y las [licencias de componentes y fuentes](../Resources/ThirdParty.json).
