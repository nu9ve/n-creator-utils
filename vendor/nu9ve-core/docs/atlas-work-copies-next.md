# Copias de trabajo de Atlas entre discos

**Pedido del 2 de diciembre de 2026.** Procesar Atlas en la M4 sobre SUBSSD y disponer de una copia completa para análisis en nove en la M1 sobre ESSD. La transferencia SSD1 → MEDIA continúa por su cuenta. Esta propuesta queda para la sesión de los productores y del core. La copia sellada y su detección quedan por implementar.

## Autoridad y contenido

- **Atlas** publica un corte por perfil y corrida terminada. El identificador de mosaico enlaza geometría y salidas. Un ID de publicación identifica también cambios de etiquetas, métricas o salidas sobre el mismo mosaico. Atlas prepara una copia consistente del estado SQLite con su mecanismo de backup, más los juicios y anotaciones hasta ese corte.
- **nüün** conserva la autoridad sobre originales y misiones. Su siguiente entrega es un **plan separado de copia de resultados**, autorizado por volumen origen y destino. MEDIA conserva su función de archivo. El plan de resultados no participa en la liberación de SD ni pisa bibliotecas o copias de otro plan.
- **nove** registra lo publicado en ESSD como fuente de sólo lectura. Las etiquetas, variantes y salidas hechas en nove tienen sus propias revisiones. Una devolución de juicios entre productores requeriría un intercambio explícito por evento e ID.

El paquete lógico comprende JPG y metadatos de misión de los que dependa el corte, poses/DSM/ortofotos por fecha y luz con procedencia, capas de consulta y sus clases, vectores de cobertura y faltantes, candidatos y rasgos, evidencia y juicios, láminas y sus adjuntos, además de **`bench/atlas.ndjson`**, el banco por etapa y los recibos **`ingest/runs/<perfil>/`**. Identificar por separado los intermedios regenerables y los pesos requeridos por hash. Si un JPG ya existe como copia verificada de nüün, referenciar sus bytes por identidad y hash. El comando actual de Atlas `sync --results` sirve de puente para derivados y juicios, y omite tanto el directorio de benchmarks como los recibos de ingesta.

## Pedido a la sesión de nüün y del core

1. **Atlas/nüün:** emitir un manifiesto cerrado y portátil con perfil, publicación, revisión de mosaico, versión/commit, dependencias y archivos por ruta relativa, tamaño y SHA-256. Conservar los IDs de corridas de benchmark. Informar faltantes antes de transferir y mantener privados los paths locales y los juicios. Usar identidad de volumen para el plan y rutas relativas para sus archivos. [Volúmenes](../contracts/nu9ve-volume-v1.md)
2. **nüün:** preparar en el destino fuera de la ruta publicada, reusar bytes con recibo verificado cuando coincidan, copiar y verificar los faltantes, comprobar que la fuente sigue en el corte acordado y publicar el sello de destino al final. Un corte incompleto queda pendiente. Reintentar el mismo corte es idempotente. Una desconexión o conflicto conserva el último corte válido. El recibo señala los pendientes y no sustituye archivos de otro corte.
3. **Core:** revisar qué puede compartir una segunda app del manifiesto y recibo de copia. [Artefactos](../contracts/nu9ve-artifact-v1.md) ya cubre resultados presentables con hashes y [exportación](../contracts/nu9ve-export-v1.md) cubre referencias a volumen para datos grandes. Esta propuesta conserva esos límites y prevé una publicación por directorio con muchos archivos, sin empaquetarlos todos en un ZIP ni cambiar contratos vigentes.
4. **nove:** ofrecer actualización manual y luego, si se habilita por biblioteca, detectar cambios del sello, no de archivos a medio copiar. El motor calcula el plan a partir de dependencias y hashes de los componentes. Un benchmark nuevo sólo actualiza Benchmarks. Una etiqueta nueva invalida evaluación y salidas que la consumen. Un mosaico nuevo invalida las capas y salidas que lo usan. Mostrar el plan, conservar el último resultado válido y no volver a encolar la misma combinación de corte, receta e insumos. La ejecución programada necesita autorización propia.

## Referencia de paridad para Calzada

Pedido a la sesión de Atlas: incluir, para un corte congelado de QA, tanto `calzada.json` como una cuadrícula de referencia con máscara vial, pasada y luz por celda, capas por clase y distancia al mapa publicado. Nove ya tiene un lector para fijar la revisión y el SHA-256 de esa entrada y cotejar la agregación Rust. La cuadrícula es evidencia de comparación durante la migración. El cálculo de máscaras a partir de los insumos registrados queda del lado de nove. [Entrada de Calzada](../../nove/docs/contracts/geo-atlas-v1.md#cálculo-nativo-de-calzada-desde-una-cuadrícula-fijada).

## Insumos de revisión y salidas para un corte de QA

- **Atlas:** junto con `capas-provisional.geojson`, declarar `inputs.mosaic_revision` y la referencia exacta a esa vista en el manifiesto de la exportación. Incluir el registro de contornos, tramos con longitud, cobertura y peso, las copas y el ranking mixto de la galería para cotejar fichas y SVG. Conservar la identidad de cada candidato, también en colas de consulta.
- **Atlas y nüün:** para cotejar recortes en la M1, incluir un manifiesto `atlas-photo-sources/1` por revisión de fotos, con perfil, corte, clave de capa si aplica y las rutas relativas a poses Atlas v1, DSM, catálogo y originales identificados en el catálogo. Referenciar los originales ya verificados por identidad y hash. El conjunto debe poder registrarse bajo una raíz de la copia publicada, con hashes y sin rutas de montaje de la M4. [Contrato de nove](../../nove/docs/contracts/labeling-v1.md#recorte-por-pose-desde-el-jpeg-original).

## Proyección para Flujos de nove

Nove ya compara un inventario lógico `nove-atlas-inventory/1` de hashes por componente y dependencias, sin abrir rutas ni despachar jobs. Un incremento identifica la publicación base exacta y puede contener sólo Benchmarks. Esta vista del consumidor queda subordinada al futuro sello y a la verificación de sus archivos. Atlas y nüün deben conservar hashes de componentes y linaje al publicar para poder derivar ese inventario. [Contrato de nove](../../nove/docs/contracts/geo-atlas-v1.md#plan-de-actualización-de-atlas).

El consumidor de nove ya admite manualmente `nove-atlas-destination/1` con fixtures. Revalida los archivos antes de publicar y acepta incrementos de sólo Benchmarks ligados a la última publicación base. Este formato local permite probar el flujo antes de que Atlas y nüün emitan un sello compartido. La producción del sello, la transferencia al ESSD y el cotejo real siguen como entregas del convenio. [Admisión en nove](../../nove/docs/contracts/geo-atlas-v1.md#admitir-una-copia-sellada-y-aplicar-el-plan).

## Evidencia pendiente

Probar primero con fixtures una copia inicial, incremento de sólo benchmarks, copia interrumpida, reanudación, archivo cambiado, ausencia del disco y dos publicaciones del mismo mosaico con juicios diferentes. Después, con ambos discos libres, cotejar origen y destino en un perfil real y probar que M1 y M4 abren las mismas revisiones y salidas. QA de Windows con el mismo manifiesto y rutas relativas. La revisión de esta propuesta no inicia copias ni jobs.
