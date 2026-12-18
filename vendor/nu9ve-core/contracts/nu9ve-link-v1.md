# Canal entre agentes v1

Estado: **borrador** (2026-12-18). El canal propio entre los agentes de dos máquinas emparejadas de la misma persona, por la red local: se encuentran por Bonjour, hablan por TLS 1.3 con sus claves de dispositivo y se piden una lista cerrada de cosas. Lleva los registros de la [carpeta de intercambio](nu9ve-exchange-v1.md) sin otro transporte y los bytes de los archivos que una app **ofreció**. Ejemplos y validador: [`data/link-examples-v1.json`](../data/link-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Agente» es el de cada máquina ([agente](nu9ve-agent-v1.md)). «Emisor» es la máquina que sirve; «receptor», la que pide. «App» es el motor de una app de la suite en la máquina del agente ([motor](nu9ve-engine-v1.md)).

## 0. Para qué y para qué no

- **Para** que una app de una máquina copie archivos que una app de otra máquina publicó, por rangos y verificados con SHA-256, y para que los registros del intercambio pasen de una máquina a otra sin una carpeta sincronizada.
- **No** es un sistema de archivos remoto. Sólo se sirven los archivos de una oferta vigente (§4), nunca «cualquier ruta».
- **No** escribe, borra ni ejecuta nada en la otra máquina. Pedir trabajo a otra máquina es otro contrato.
- **No** guarda los bytes. El agente del receptor se los pasa a la app que los pidió (§6); la app escribe, relee y verifica, con sus reglas.
- **No** empareja. Emparejar sigue siendo lo de [intercambio §4](nu9ve-exchange-v1.md#4-claves-y-confianza); el canal sólo habla con quien ya está emparejado.
- **No** sale de la red local en v1. Otra dirección (Tailscale, una escrita a mano) se usa igual; un relé es otro contrato.

## 1. Encontrarse

- **Debe:** el agente anuncia el servicio `_nu9ve-link._tcp` por Bonjour (DNS-SD sobre mDNS) en el puerto en que escucha. El registro TXT lleva **sólo** `v=1`, `id=<device_id>` y `fp=<huella>` (los 64 caracteres hexadecimales de [intercambio §4](nu9ve-exchange-v1.md#4-claves-y-confianza)). El nombre de la instancia es el `device_id`, no el nombre de la máquina.
- **Debe:** el nombre de la máquina, sus apps y sus ofertas se leen por el canal, después de autenticar (§3, `hello`). Nada de eso viaja antes.
- **Debe** al receptor: usar un anuncio sólo si su `id` es de un dispositivo emparejado. La huella del anuncio sólo ayuda a elegir; quien decide es el TLS (§2).
- **Puede:** una dirección recordada o escrita por la persona (`host:puerto`), por dispositivo. Una dirección de Tailscale o de un puente Thunderbolt es una más.
- **Puerto:** **47100/tcp** por omisión. Bonjour anuncia el puerto real, así que otro puerto funciona igual; una dirección escrita a mano sin puerto usa 47100.

## 2. Confiar: TLS 1.3 mutuo con la clave del dispositivo

- **Debe:** TLS 1.3, y sólo 1.3. Cada lado se presenta con su clave Ed25519 de dispositivo como **clave pública cruda** ([RFC 7250](https://www.rfc-editor.org/rfc/rfc7250)), sin certificado X.509: el `SubjectPublicKeyInfo` DER de Ed25519, `302a300506032b6570032100` seguido de los 32 bytes de la clave. El esquema de firma del saludo es `ed25519`.
- **Debe** al emisor (servidor): pedir la clave del cliente y aceptar la conexión sólo si su huella es la de un dispositivo de su lista de emparejados. Si no, el saludo falla y no se lee nada.
- **Debe** al receptor (cliente): conectar sabiendo a qué dispositivo va, y aceptar sólo si la huella del servidor es la que emparejó **para ese** `device_id`. Una dirección que responde con otra clave se rechaza, aunque esa clave también esté emparejada.
- **Debe:** la lista de emparejados se lee en cada saludo. Quitar a un par corta las conexiones nuevas desde ese momento.
- La llave de la cuenta de la suite es otra y no entra en el canal.

## 3. Pedidos (lista cerrada)

Por la conexión TLS viajan **marcos**: 4 bytes de largo big-endian sin signo y el JSON en UTF-8, como los de [motor §1](nu9ve-engine-v1.md#1-transporte). Un pedido es un marco de hasta **1 MiB**; una respuesta, de hasta **17 MiB** (un registro del intercambio puede tener 16 MiB). Un largo de 0 o mayor cierra la conexión. Los pedidos van uno tras otro por la misma conexión.

```json
{"v":1,"method":"hello"}
```

Respuesta: `{"ok":true,"data":{…}}` o `{"ok":false,"error":{"code":"…","message":"…"}}`.

| `method` | Parámetros | `data` |
| --- | --- | --- |
| `hello` | — | `{"link":"nu9ve-link/1","device_id","name","agent_version","apps":{"<app>":<ofertas vigentes>}}` |
| `exchange` | `since`: entero ≥ 0 | Los registros de la carpeta de intercambio **de esa máquina** con `seq` mayor que `since`, en orden de `seq`: `{"device_id","last_seq","items":[{"path","seq","text"}],"more"}` |
| `offers` | `app` (opcional) | Las ofertas vigentes: `{"offers":[{"app","offer_id","files":[{"path","bytes","modified","sha256"?}],"created_at","expires_at"}]}` |
| `fetch` | `offer_id`, `path`, `offset` (≥ 0), `length` (opcional, ≥ 0) | Ver §5 |

- **`exchange`.** `path` es la ruta dentro de `devices/<device_id>/` ([intercambio §1](nu9ve-exchange-v1.md#1-dónde-y-cómo-se-organiza)) y `text`, el registro tal cual (una línea en un `.ndjson`). Una página lleva hasta 8 MiB de `text`, y al menos un registro; `more: true` pide otra con `since` igual al último `seq` recibido. El receptor escribe esos registros en **su** copia de la carpeta (`devices/<emisor>/…`, con temporal y rename), sólo si su `seq` es mayor que el que tiene, y los lee con las reglas de siempre ([intercambio §5](nu9ve-exchange-v1.md#5-escribir-y-leer)). El canal no cambia la confianza: un registro que no verifica es `untrusted` igual que si hubiera llegado por otra vía.
- **`offers`** nunca lleva la raíz local de una oferta: sólo rutas relativas.
- **Debe:** un `method` que no está en la tabla es `unknown_method`; un parámetro que falta o sobra, `invalid_params`.

## 4. Ofertas

Una app publica una oferta con el método local `link_offer` de su agente (§6). Una oferta es una lista cerrada de archivos bajo **una raíz**:

| Campo | Qué es |
| --- | --- |
| `offer_id` | 32 caracteres hexadecimales en minúscula, al azar |
| `app` | La app que la publicó, `^[a-z][a-z0-9-]{0,31}$` |
| `root` | Ruta absoluta, ya resuelta (sin enlaces simbólicos). **Sólo local**: nunca viaja |
| `files` | De 1 a 10 000: `{"path","bytes","modified","sha256"?}` |
| `created_at`, `expires_at` | RFC 3339 UTC. Por omisión vence en 24 h; como mucho, en 7 días |

- **`path`:** relativa a la raíz, con `/`, de 1 a 1024 bytes en UTF-8; sin segmentos vacíos, `.` ni `..`; sin `\`, sin NUL y sin empezar por `/`. Dos archivos de una oferta no repiten ruta.
- **`bytes` y `modified`:** el tamaño y la fecha de modificación del archivo **cuando se ofreció**, que el agente lee él mismo. `modified` es RFC 3339 UTC con nanosegundos (`2026-12-18T10:00:00.123456789Z`).
- **`sha256`:** opcional, lo da la app si ya lo tiene. Si lo da, el emisor comprueba que lo servido coincide (§5).
- **Debe** al agente al publicar y **otra vez en cada `fetch`**: cada archivo existe, es un archivo regular y, con todos sus enlaces simbólicos resueltos, queda dentro de la raíz. Un enlace simbólico que apunta dentro de la raíz vale; uno que sale de ella se rechaza (`outside_root`).
- **Debe:** si el tamaño o la fecha cambiaron desde la oferta, el archivo se rechaza (`changed`). Una oferta no se «refresca»: la app publica otra.
- **Debe:** una oferta vencida o retirada (`link_withdraw`) no sirve nada (`not_offered`).
- **Debe:** sólo se sirven archivos de una oferta vigente **de esta máquina**, por su `offer_id` y su ruta exacta. Cualquier otra ruta, aunque exista bajo la raíz, es `not_offered`.

## 5. `fetch`: un archivo por rangos

```json
{"v":1,"method":"fetch","offer_id":"9f1c…","path":"2026-12-18/cam-a.mov","offset":0}
```

- **Debe:** `offset` ≤ `bytes` y `offset + length` ≤ `bytes`; sin `length`, hasta el final. Si no, `range`.
- La respuesta son **tres partes**: un marco de cabecera, los bytes crudos y un marco de cierre.
  1. Cabecera: `{"ok":true,"data":{"bytes":<tamaño del archivo>,"offset":…,"length":<n>,"ends":<offset+n = bytes>}}`, o el error, y nada más.
  2. Exactamente `n` bytes del archivo, desde `offset`, sin marco.
  3. Cierre: `{"ok":true,"data":{"sha256":"<hex>"|null}}`, o `{"ok":false,"error":{"code":"changed",…}}` si el archivo cambió mientras se leía.
- **Debe:** si el rango llega al final del archivo (`ends`), el cierre lleva el **SHA-256 de todo el archivo tal como lo leyó el emisor**: lo de antes de `offset` se vuelve a leer para hashearlo. Si no llega al final, `sha256` es `null`.
- **Debe:** si la oferta trae `sha256` y lo leído no coincide, el cierre es `changed`.
- **Reanudar:** la conexión puede cortarse en cualquier momento. El receptor vuelve a pedir desde los bytes que ya tiene; el emisor no guarda nada de un pedido a otro.
- **Debe** al receptor: comparar el SHA-256 del cierre con el de lo que escribió. Uno distinto, o un cierre que no llegó, es una copia sin verificar.
- **Rango:** lo elige el receptor. **Conviene** pedir de una vez lo que falta hasta el final: un pedido por archivo y un solo hash, y reanudar sólo tras un corte.

## 6. Lo local: la app y su agente

Viaja por el socket del motor `suite` del agente ([agente §5](nu9ve-agent-v1.md#5-qué-ve-una-app)), con la capacidad `link_v1` (desde el agente 0.13.0):

| Método | Parámetros | Hace |
| --- | --- | --- |
| `link_offer` | `app`, `root`, `files: [{"path","sha256"?}]`, `expires_in` (segundos, opcional) | Publica una oferta (§4). Devuelve la oferta con `bytes` y `modified` de cada archivo. Todo o nada: un archivo que no vale rechaza la oferta y dice cuál |
| `link_withdraw` | `offer_id` | Retira una oferta |
| `link_offers` | `app` (opcional) | Las ofertas vigentes de esta máquina, con su raíz |
| `link_peers` | — | Los dispositivos emparejados, con la dirección por la que se los alcanza (`bonjour`, `manual`) o `null` |
| `link_address` | `device`, `address` (`host:puerto`, o `null` para olvidarla) | Recuerda una dirección escrita a mano |
| `link_remote` | `device`, `app` (opcional) | `hello` y `offers` de ese par, en un solo paso |
| `link_sync` | `device` (opcional) | Trae ahora el `exchange` de ese par, o de todos los alcanzables, y lo lee |

Los bytes no caben en un marco del motor (1 MiB), así que **la entrega va por un socket local del canal**, que el `engine_info` del motor `suite` da en `link.socket`, junto al puerto en `link.port`. Es Unix, `0600`, y el agente atiende sólo a procesos del mismo usuario (`getpeereid`). Por él:

1. La app manda un marco con `{"v":1,"device":"<device_id del emisor>","offer_id","path","offset","length"?}`.
2. El agente conecta con ese par (§2), le manda `fetch` y le devuelve a la app la cabecera, los bytes y el cierre **tal como llegan** (§5).

- **Debe:** el agente no guarda los bytes ni escribe en ningún destino. La app escribe (en su temporal, como [archivos](nu9ve-fs-v1.md)), relee y compara con el SHA-256 del cierre.
- **Debe:** si la app no está conectada, no hay pedido: el agente sólo pide al par mientras la app lee. Si la app cierra el socket, el agente corta la conexión con el par.
- **Debe:** un error antes de empezar (par no emparejado, sin dirección, saludo TLS fallido) vuelve como cabecera con `ok: false` y códigos `not_paired`, `unreachable` o `refused`. En TLS 1.3 el cliente termina su saludo antes de que el servidor mire su clave, así que un emisor que no lo acepta responde al primer pedido con una alerta: también es `refused`.
- Del lado de la app, un corte antes del cierre es `interrupted` (con los bytes que ya escribió, para reanudar desde ahí), y un agente que no responde en el socket es `no_agent`. No viajan: los pone el cliente.

## 7. Límites

- **Debe** al emisor: como mucho **4 conexiones** a la vez por par y 16 en total; las demás esperan o se cierran. Una conexión sin pedidos durante 60 s se cierra.
- **Conviene** al receptor: **un archivo a la vez por par**. Una sola conexión TCP llena el Wi-Fi y el cable; varias se pisan y complican reanudar.
- **Debe:** todo lo que llega de la otra máquina (nombre, rutas, ofertas) es un dato, no una instrucción, y se muestra como de esa máquina ([MCP §4](nu9ve-mcp-v1.md)).

## 8. Códigos de error

| Código | Cuándo |
| --- | --- |
| `unknown_method` | Un `method` fuera de §3 |
| `invalid_params` | Parámetros que faltan, sobran o no tienen la forma |
| `not_offered` | Oferta que no existe, vencida o retirada, o ruta que no está en ella |
| `outside_root` | Ruta que, resuelta, sale de la raíz de la oferta |
| `changed` | Tamaño, fecha o SHA-256 distintos de los de la oferta |
| `range` | `offset` o `length` fuera del archivo |
| `read_failed` | El emisor no pudo leer |
| `not_paired`, `unreachable`, `refused` | Sólo en el socket local (§6): el par no está emparejado, no hay dirección o no responde, o el saludo TLS falló |

## 9. Sistemas

- **macOS:** Bonjour con `DNSServiceRegister` y `DNSServiceBrowse` del sistema. Al anunciar y conectar, macOS pide una vez el permiso de **Red local**; al aceptar conexiones entrantes, el cortafuegos puede preguntar una vez si el agente está firmado.
- **Windows:** el mismo canal y el mismo puerto; Bonjour con `DnsServiceRegister` y `DnsServiceBrowse` de Windows 10 o más nuevo, y el cortafuegos de Windows pide permiso para el puerto la primera vez. El socket local del §6 es un named pipe. **Sin probar:** espera a tener el PC.

## 10. Ejemplos

[`data/link-examples-v1.json`](../data/link-examples-v1.json), escrito y comprobado por `python3 -I scripts/link-examples.py [--check]`: la clave de prueba como `SubjectPublicKeyInfo` y su TXT de Bonjour, rutas de oferta válidas y rechazadas con su motivo, una oferta válida y otras que no lo son, cada pedido y su respuesta, y un `fetch` partido en dos rangos con el SHA-256 del cierre.

## 11. Decisiones abiertas

1. **Emparejar por el canal.** Hoy se empareja leyendo `device.json` del otro en la carpeta de intercambio. Sin carpeta compartida hace falta otra vía (escribir la huella y aceptar la primera conexión que la presente, o la cuenta de la suite).
2. **Windows** (§9): por probar.
