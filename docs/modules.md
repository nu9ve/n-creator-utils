# Mapa de módulos

El mapa de ownership y reglas de cambio está en [development](development.md#dónde-implementar-cada-cambio); el estado vigente en [STATUS](STATUS.md). Esta página conecta el núcleo nuevo con los brazos anteriores.

```text
nu9ve.py
  save → media.save → planner / transfer / catalog
  media → cli / service → ingest, library, recovery, publication, captures
    recipes → reglas como datos: familias de tarjeta, dispositivos por EXIF, tags de modelo, flujos de misión
              (planner/volumes/layout/missions/dng las leen; el plan congela id + digest; RPC `recipe` de lectura)
    missions, dng → registro de misiones de dron y DNG a pedido (Atlas)
    collection_release → M1: liberar una carpeta viva contra copias idénticas en archivos registrados (Papelera)
    living → M2: respaldo incremental de una carpeta viva, con versiones en `_nuun/versions` y tabla `living_files`
    storage_index → mapa de discos: índice derivado, sólo lectura de los discos
    rpc → una petición JSON; mcp → herramientas de lectura por stdio
  inspect → manager.inventory
  doctor → configuration / constants / herramientas del legado
  legacy-save → manager.file.save_files
  download / split → manager.file → yt-dlp / scdl / demucs

native/Nuun
  UI/modelo → NuunCore JSON/Process → nuun-engine (rpc-serve / rpc)
  eventos de volúmenes + FSEvents de captura configurada
```

El motor no importa constantes globales de destinos del legado. Su registro/configuración viven en el catálogo local. `save all` toma las tarjetas que ve la app (`source_cards`), desde F5 (g) sin el mapa histórico de `config.local.json`; no hereda automáticamente raíces como destinos registrados.

`manager/video.py` y `manager/audio.py` siguen atendiendo metadata de los flujos antiguos. `hardware/` conserva drivers y pruebas manuales MIDI; `utils/` experimentos antiguos incompletos; `playground/` scripts manuales con posibles efectos reales/S3. No cargarlos desde la app idle ni eliminarlos sin confirmar usos. `social/` no tiene una implementación conectada.

El editor interno `clipper/` fue retirado. Fuentes de verdad externas: captura Stalker, edición/perfiles/queue Clipper y geografía Atlas. [Índice de contratos](contracts/README.md).
