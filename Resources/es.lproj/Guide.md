# Guía de uso de Leafglide

Pulsa **⌘O** para abrir uno o varios archivos. También puedes arrastrar documentos Markdown, archivos TXT o carpetas a la ventana. Leafglide abre los originales en modo de solo lectura.

## Orientarte en el documento

En la barra lateral, **Índice** muestra los títulos del documento. Al contraer una sección, su título sigue resaltado mientras lees sus apartados. **Archivos** muestra los documentos abiertos en esta ventana, incluso si solo hay uno. Al abrir una carpeta, verás su contenido en ese mismo lugar.

- **⌥⌘J** sitúa el foco en la sección actual del índice. Recorre los títulos con ↑ y ↓. Usa ← para contraer o subir un nivel y → para expandir o bajar. Pulsa Retorno o la barra espaciadora para ir al título y Esc para volver al texto sin saltar.
- **⌘J** abre la búsqueda en el índice. Pulsa **⌘L**, escribe un número de línea y pulsa Retorno para ir a esa línea del código fuente.
- **⌘[** vuelve a la posición anterior y **⌘]** avanza. Pulsa **⌘Y** para buscar por archivo, título o texto en el historial de la pestaña.

Para comparar pasajes, mantén pulsada ⌘ al hacer clic en un enlace interno o a otro Markdown local. Se abrirá en la pestaña contigua. Al cerrarla con **⌘W**, volverás al texto anterior. Los enlaces web se abren en el navegador. Al pulsar un número de nota al pie, irás a la nota. Pulsa su número para volver a la referencia.

## Carpetas y pestañas

Abre una carpeta con **⇧⌘O** y pulsa **⇧⌘F** para abrir la búsqueda por nombre de archivo y texto, también en las subcarpetas. Los resultados exactos aparecen primero. Usa ↑ y ↓ para elegir y Retorno para abrir. Esc cierra la ventana de búsqueda. La lista muestra hasta 10.000 elementos. Usa el botón de actualización si faltan cambios. **… → Cerrar carpeta** conserva las pestañas abiertas.

El árbol oculta las carpetas sin archivos Markdown visibles. Haz clic en un archivo para abrirlo en su propia pestaña. Si ya está abierto, pasarás a esa pestaña. Una flecha señala los documentos que están fuera de la carpeta.

Al abrir varios documentos a la vez, se muestra el último y los demás se leen al seleccionar sus pestañas. Si sueltas varias carpetas, solo se abre la última en esa ventana.

| Acción | Atajo |
| --- | --- |
| Buscar pestañas abiertas por nombre o ruta | ⌘P |
| Pestaña anterior o siguiente | ⇧⌘[ o ⇧⌘] |
| Buscar archivos recientes | ⌥⌘O |
| Reabrir la última pestaña cerrada | ⇧⌘T |
| Cerrar la pestaña o la ventana | ⌘W o ⇧⌘W |

Leafglide se cierra al cerrar la última ventana de lectura. Mientras la ventana siga abierta y el historial esté activo, puedes recuperar hasta diez pestañas cerradas. Borrar la lista de recientes también vacía esa lista temporal.

**⌘N** Nueva ventana · **⌘T** Nueva pestaña · **⇧⌘O** Abrir carpeta

**Ajustes de lectura → General → Abrir carpeta**　Preguntar siempre / Ventana actual / Nueva ventana

## Buscar y leer

Pulsa **⌘F** para buscar o **⌘E** para buscar el texto seleccionado. Con **Aa** puedes distinguir mayúsculas. Salta entre resultados con **⌘G** y **⇧⌘G**. Usa ↑ y ↓ para recorrerla. Pulsa Retorno para volver al texto o Esc para cerrar la búsqueda.

Con una carpeta abierta, **⇧⌘F** busca en los nombres y el texto de los documentos Markdown de la carpeta y sus subcarpetas. Si no hay ninguna abierta, busca en los nombres y el texto de los documentos abiertos en todas las ventanas.

En el lector, busca «Ecuación» o «diagrama» para localizar fórmulas y diagramas. Se puede buscar el texto alternativo de las imágenes. Para buscar una URL, una variable o una etiqueta de Markdown, cambia al código con **⌘/**. El número de resultados puede variar entre vistas.

Pulsa **⌘, → Lectura** para ajustar el tipo de letra, el interlineado, el ancho y el aspecto. Usa **⌘+** y **⌘−** para cambiar el tamaño y **⌘0** para restablecerlo. En VoiceOver, usa el rotor para recorrer títulos, enlaces, imágenes y tablas. **Documento completo** permite seleccionar texto fuera de la pantalla.

## Copiar y editar

Haz doble clic para seleccionar una palabra y triple clic para un párrafo. **⌘A** y **⌘C** copian el texto de lectura. Para conservar las marcas, elige **Edición → Copiar Markdown original**.

- En tablas anchas, desliza horizontalmente o pulsa **⌥←** y **⌥→**. Copia una celda o una fila desde el menú contextual. **Copiar tabla** permite elegir entre Markdown y TSV para Excel o Numbers.
- Pulsa una fórmula para copiar su TeX. Haz clic con el botón secundario para ampliarla o ver el código. Pulsa un diagrama para ampliarlo. Si no se puede dibujar, consulta su código Mermaid.
- Pulsa una imagen para abrirla, haz doble clic para ampliarla y arrastra para moverte. **⌘9** la ajusta a la ventana y Esc cierra la vista.

Pulsa **⇧⌘E** para elegir un editor externo. Puedes recordarlo para próximas veces o elegirlo en **Ajustes de lectura → General**. Al guardar, Leafglide intenta mantener tu posición. Si hay texto seleccionado, podrás copiarlo antes de actualizar. Pulsa Esc para desmarcarlo o elige **Actualizar ahora** para ver la nueva versión. **⌥⌘R** muestra los cambios recientes y permite ir al código afectado.

Para leer un documento que sigue creciendo, pulsa **⌥⌘L**. El lector salta al final y sigue el texto nuevo. Desplazarte hacia arriba o saltar a otra sección pausa el seguimiento. Pulsa de nuevo el atajo para reanudarlo.

## Idioma, historial y acceso

Vuelve a esta guía con **Ayuda → Guía de uso**. Elige **⌘, → General → Idioma** para cambiar el idioma de la app o seguir el del sistema.

En **Inicio e historial** puedes restaurar ventanas y pestañas al iniciar, mostrar la página de inicio conservando posiciones o dejar de guardar el historial. Esta última opción pide confirmación y borra la lista de recientes, las posiciones, las sesiones y las pestañas cerradas. Los archivos originales se conservan. Si solo quieres ordenar la página de inicio, **Borrar lista** conserva las posiciones de lectura.

Las imágenes externas HTTPS están desactivadas por omisión. Al cargarlas, el servidor recibe tu dirección de red. Para enlaces o imágenes locales, autoriza solo la carpeta necesaria. **General → Olvidar permisos de carpetas** cierra los árboles de carpetas y mantiene disponibles los documentos abiertos.

En «Elegir sitios…» puedes autorizar imágenes solo en este documento o confiar siempre en un sitio HTTPS. Gestiona la lista en los ajustes generales. HTTP no está cifrado. Permítelo manualmente solo para este documento.

Si mueves un archivo, elige **Localizar…** e indica su nueva ubicación. Si aún ves la última versión legible, **Copiar código** permite recuperarla mientras siga en memoria. La app carga los archivos UTF-8 grandes por secciones según se necesitan. Para documentos muy complejos, prueba a dividirlos en archivos más pequeños.

Elige **Guardar como…** para guardar una copia de la última versión legible.

## Marcadores y notas

Pulsa **⌘D** para añadir o quitar un marcador. Selecciona texto, escribe una nota con **⇧⌘N** y guárdala con **↩**. En Marcas (**⌥⌘3**) puedes buscar en un archivo o en todos, ocultar las marcas y exportarlas a Markdown. Las rutas, los fragmentos y las notas permanecen en el Mac aunque borres el historial. El archivo original no cambia. Si cambia el texto, vuelve a vincular las marcas sin vincular.

**⇧↩** · Nueva línea

Al seleccionar texto, usa la barra para añadir una nota, copiar o poner o quitar un marcador. Para ocultarla, desactiva **Mostrar barra al seleccionar texto** en **Ajustes de lectura**.

Haz clic en el texto con subrayado de puntos para leer la nota. Los enlaces siguen abriéndose como antes. Haz clic derecho y elige «Ver nota». Si cambia un archivo grande, se buscan los pasajes movidos cuando dejas de desplazarte.

## Vista rápida en el Finder

En **Leafglide → App predeterminada y Vista rápida…**, elige **Usar por omisión** para abrir los archivos Markdown con Leafglide. En **Ajustes por extensión** puedes elegir otra app para cada grupo de extensiones.

El aviso de la página de inicio solo aparece si otra app abre los archivos `.md` de forma predeterminada. Pulsa **Configurar…** en el aviso de la página de inicio para ajustar la app predeterminada y Vista rápida. Si cierras el aviso, volverá a aparecer al cabo de una semana. Si lo cierras por segunda vez, no volverá a mostrarse. Siempre puedes acceder a esos ajustes desde el menú **Leafglide**.

Pulsa **Ajustes de Vista rápida…** y activa Leafglide en Vista rápida. En el Finder, selecciona un archivo y pulsa la barra espaciadora. La vista previa usa el idioma del sistema y es independiente de la app predeterminada. Si hay varias extensiones compatibles, macOS puede elegir otra.

La vista previa muestra el código de las fórmulas y los diagramas y hasta cinco miniaturas locales. Los archivos grandes se cargan por partes. La posición de desplazamiento es aproximada y algunas tablas o bloques de código pueden verse de otra forma. Para ver el formato completo, abre el archivo con Leafglide.
