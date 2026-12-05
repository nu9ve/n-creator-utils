# Agente de la suite v1

Estado: **vigente** desde el 2026-12-04; nüün lo instala y Stalker, SoundBender y nüün son sus clientes ([adopción](https://github.com/nu9ve/inner-core/blob/main/docs/adoption.md)). Cambia sólo por versión. Con la versión menor de la [§3.1](#31-actualizar-solo-versión-menor-del-2026-11-29) (actualizar solo). Es la primera pieza de F1 en [varias máquinas, discos y nube](https://github.com/nu9ve/inner-core/blob/main/docs/suite-devices.md#66-agente-de-la-suite--nu9ve-agent), con la decisión del usuario del mismo día (pregunta 9). Define cómo se instala, se actualiza y se encuentra el agente `nu9ve`: un proceso por usuario y máquina que guarda la identidad del dispositivo y su clave, escribe y lee la [carpeta de intercambio](nu9ve-exchange-v1.md) y, desde F2, la sesión de la cuenta. Ejemplos: [`data/agent-examples-v1.json`](../data/agent-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Agente» es el binario `nu9ve` corriendo como servicio de inicio de sesión. «Instalador» es quien lo pone en la máquina: su propio instalador o una app que lo trae dentro.

## 0. Para qué y para qué no

- **Para** que haya **un solo** agente por máquina, sea quien sea el que lo instaló, y que las apps sepan si está, qué versión es y qué puede hacer.
- **No** es el motor de una app: no guarda datos de ninguna. Les pide su catálogo por su transporte, como `nu9ve mcp`.
- **No** hace falta para que una app funcione. Sin agente, una app hace todo lo suyo y no muestra lo de dispositivos ni nube.

## 1. Dónde

| Sistema | Carpeta del agente | Arranque |
| --- | --- | --- |
| macOS | `~/Library/Application Support/nu9ve/agent/` | LaunchAgent `~/Library/LaunchAgents/xyz.nu9ve.agent.plist`, etiqueta `xyz.nu9ve.agent` |
| Windows | `%LOCALAPPDATA%\nu9ve\agent\` | Tarea programada «nu9ve agent» al iniciar sesión, sólo para ese usuario |

En la carpeta: el binario (`nu9ve` o `nu9ve.exe`) y `agent.json` (§2). Es hermana de `engines/` ([registro §1](nu9ve-registry-v1.md#1-dónde)) y de `device.json` ([dispositivo §1](nu9ve-device-v1.md#1-dónde)).

- **Debe:** `NU9VE_AGENT_DIR` (ruta absoluta) reemplaza la carpeta. En QA se usa **siempre**, y un instalador en QA **no** registra el arranque en el sistema: sólo copia y escribe `agent.json`. Si la variable no es absoluta, no hay agente.
- **Debe:** un instalador con sandbox o en un paquete MSIX escribe la carpeta real, sin virtualizar. Si no puede, no instala: un agente en el contenedor de una app sería otro agente.

## 2. `agent.json`

```json
{"contract":"nu9ve-agent/1","version":"0.3.0","build":"public","installed_at":"2026-11-22T22:00:00Z","installed_by":"nuun","binary":"nu9ve"}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `contract` | Sí | `"nu9ve-agent/1"` |
| `version` | Sí | `MAYOR.MENOR.PARCHE`, enteros sin ceros a la izquierda |
| `build` | Sí | `public` (sin nube) o `cloud` (con `nu9ve-cloud` de `inner-core`, [apps con y sin la parte privada §2](../docs/suite-modules.md#2-la-regla-principal-las-apps-piden-lo-privado-no-lo-enlazan)) |
| `installed_at` | Sí | RFC 3339 en UTC con `Z` |
| `installed_by` | Sí | `installer`, o el nombre de la app que lo instaló (como en el [registro](nu9ve-registry-v1.md#2-archivo)) |
| `binary` | Sí | El nombre del ejecutable dentro de la carpeta: `nu9ve` o `nu9ve.exe` |

- **Debe:** UTF-8 sin BOM, un objeto JSON, como mucho 4 KiB. El lector ignora campos que no conoce y trata como ausente un archivo inválido.

## 3. Versión: gana la más nueva

Un instalador trae una versión `(v, build)` y encuentra la instalada `(i, build_i)`, o ninguna. Lo que hace:

| Caso | Acción |
| --- | --- |
| No hay agente, o `agent.json` es inválido | `install` |
| `v` mayor que `i`, y no baja de `cloud` a `public` | `offer_update`: una app lo ofrece en Ajustes («Actualizar»); el instalador propio, a quien lo corrió |
| `v` igual que `i`, y `build` es `cloud` sobre `public` | `offer_update` |
| `v` igual, mismo `build` | `keep` |
| `v` menor que `i` | `keep`: **nunca** se baja de versión |
| `build` `public` sobre un `cloud` instalado, de cualquier versión | `keep`: la nube se actualiza con su propio instalador |

- **Debe:** las versiones se comparan por sus tres números, en ese orden.
- **Debe:** una app **nunca** instala en silencio un agente que no está: «Instalar el agente» lo pide la persona en Ajustes. **Actualiza** sin preguntar sólo como dice §3.1; fuera de eso, ofrece «Actualizar» en Ajustes.

### 3.1 Actualizar solo (versión menor del 2026-11-29)

Decisión del usuario del 2026-11-29: el agente se pone al día solo cuando una app oficial de la suite trae uno más nuevo. No hay red ni servidor de versiones: el agente nuevo llega con la build de una app, y la primera que se abra lo instala.

Una app corre, al arrancar y sin preguntar, `nu9ve agent install --by <app> --auto` con el binario que trae. Es ese binario el que decide, con todas estas condiciones, en este orden. La primera que falla da el motivo y deja el agente como estaba:

| # | Condición | Si no, `auto` |
| --- | --- | --- |
| 1 | No es QA: `NU9VE_AGENT_DIR` no está puesta | `qa` |
| 2 | Hay un agente instalado (`agent.json` válido). Si no, se ofrece «Instalar el agente», como siempre | `ask_install` |
| 3 | §3 resuelve `offer_update` (más nueva, y nunca `public` sobre `cloud`) | `keep` |
| 4 | El binario está dentro del paquete de una app (`<Nombre>.app`, el de más afuera) | `not_in_app` |
| 5 | Ese paquete está en `/Applications` o en `~/Applications`: no vale una build de desarrollo, ni una carpeta de QA, ni un DMG montado | `app_elsewhere` |
| 6 | El paquete está firmado, válido (estricto y con sus recursos), por un **Team ID de la suite** | `unsigned` si no tiene firma de equipo (ad hoc) o es inválida; `team_not_suite` si es de otro equipo |
| 7 | El binario del agente está firmado por **el mismo** Team ID que la app que lo trae | `team_mismatch` |

Si pasan las siete, `auto` es `update` y se instala exactamente como en §4: copia, `nu9ve --version`, parar el agente, rename y arrancarlo de nuevo; si algo falla, queda el anterior y el resultado lo dice. `agent.json` guarda `installed_by` con el nombre de la app.

- **Team IDs de la suite:** `CL6T53DD56`. Uno nuevo entra sólo por una versión menor de este contrato.
- **Debe:** la firma se lee del sistema, como en el [registro §10.4](nu9ve-registry-v1.md#104-comprobaciones-antes-de-lanzar), con el requisito `anchor apple generic and certificate leaf[subject.OU] = "<Team ID>"`. Cuenta la firma de desarrollo (Apple Development) y la de distribución (Developer ID).
- **Debe:** un agente ad hoc instalado se reemplaza por uno firmado: la confianza sube. Lo contrario no pasa nunca, porque el que llega siempre está firmado por la suite.
- **Debe:** la app no repite estas reglas: llama al binario que trae y lee su respuesta (§5). La respuesta es un objeto con `auto` y, si se actualizó, lo mismo que `install`. Un motivo distinto de `update` **no** es un error: la app sigue con lo de §5 («Actualizar» en Ajustes si el estado es `outdated`).
- **Debe:** después de `update`, Ajustes lo dice una vez y sin interrumpir: «Se actualizó el agente a 0.3.2».
- **En Windows**, `auto` es `unsupported` hasta que la suite tenga certificado de firma ([Windows §6](https://github.com/nu9ve/inner-core/blob/main/docs/windows-shared-next.md#6-decisión-abierta-un-certificado-de-desarrollo-para-la-suite)): sigue «Actualizar» en Ajustes.
- **El instalador propio** (§8, punto 2) no usa `--auto`: lo corre la persona, que ya eligió.

## 4. Instalar, actualizar, quitar

- **Debe:** copiar el binario a un temporal dentro de la carpeta, comprobar que `nu9ve --version` da la versión que se espera, y publicarlo con rename ([`nu9ve-fs`](nu9ve-fs-v1.md)). Después se escribe `agent.json`. Si algo falla, queda el agente anterior.
- **Debe:** al actualizar, pedir al agente que pare (cooperativo, como [motor §8](nu9ve-engine-v1.md)) antes del rename, y arrancarlo de nuevo con el arranque del sistema (`launchctl kickstart` o la tarea). No hay dos agentes a la vez.
- **Debe:** quitar el agente borra el arranque, el binario y `agent.json`. **Nunca** borra `device.json`, la clave del dispositivo ni la carpeta de intercambio: son de la persona, y otro agente que se instale después los usa.
- **Debe** en macOS: carpeta `0700`, `agent.json` `0600`, binario `0700`.

## 5. Cómo lo ve una app

Al arrancar, y cada vez que abre Ajustes, una app calcula uno de estos estados:

| Estado | Cuándo | Qué muestra |
| --- | --- | --- |
| `absent` | No hay `agent.json` válido | Ajustes ofrece «Instalar el agente», una vez, sin aviso que interrumpa |
| `installed` | Hay `agent.json`, pero su registro en `engines/` no está vivo | «El agente está instalado pero no corre», con «Arrancar» |
| `running` | Su registro está `live` ([registro §6](nu9ve-registry-v1.md#6-qué-ve-el-cliente)) | Usa lo que diga su `engine_info`: `devices_v1`, `exchange_v1`, `cloud_v1`… |
| `outdated` | Corre o está instalado, y la app trae una versión que §3 resuelve como `offer_update` | Además, «Actualizar» en Ajustes |

- **Debe:** el agente se registra como un motor más ([registro](nu9ve-registry-v1.md)), con el nombre de app `suite`. Así sus herramientas aparecen en `nu9ve mcp` como `suite_*` ([varias máquinas §7](https://github.com/nu9ve/inner-core/blob/main/docs/suite-devices.md#7-mcp-qué-se-habilita-y-cuándo)).
- **Métodos del motor `suite`** (protocolo `nu9ve-suite/1`, un marco por conexión como todo motor registrado). Con `devices_v1`: `devices` y `volumes`. Con `exchange_v1`: `where`, `leases`, `lease_take`, `lease_release` y `pull` (con `drop` lo deshace) ([intercambio §3 y §7](nu9ve-exchange-v1.md#3-qué-lleva-cada-kind)), `offer` y `unoffer` para lo que la máquina da cuando se lo piden, `shared`, `share` y `unshare` para lo que la persona marcó «en todas mis máquinas» ([exportar §5](nu9ve-export-v1.md#5-ofrecer-sola-lo-compartido)), y `app_publish`, `app_append` y `app_read` para `apps/<app>/`. Con `mcp_tools_v1`: `mcp_tools` y `mcp_call`, que dan los mismos como `suite_*`; por MCP, `lease_take`, `lease_release` y `pull` son de nivel editar, piden `grant: "edit"` y quedan en el registro de cambios del agente (`changes.ndjson`). Con `lights_v1` (agente 0.4.0): los `lights_*` de [luces §8](nu9ve-lights-v1.md#8-métodos-del-motor-suite), con su MCP `suite_lights_*`. Además `engine_shutdown`, que lo para en orden (§4). Lo que viene de otra máquina sale en campos `_untrusted`, y de lo personal, sólo su forma, también por los métodos. Para responder el pedido de un dataset, el agente pide sus bytes al motor dueño con `data_export` ([exportar un dataset](nu9ve-export-v1.md#3-cómo-lo-usa-el-agente)).
- **Conviene:** una app calcula el estado con `nu9ve agent state`, corriendo el binario que trae (sólo consulta: no es correr su propia copia), o en Rust con `nu9ve_mcp::agent::install::state_of`. Así ninguna repite las reglas de §3 y §5.
- **Debe:** **ninguna app arranca su propia copia** del agente ni lo corre desde su bundle. Si no está, no hay agente.
- **Debe:** sin agente, la app funciona completa en lo suyo. Lo que pide al agente no aparece.

## 6. Ejemplos

[`data/agent-examples-v1.json`](../data/agent-examples-v1.json): `agent.json` válidos e inválidos, la comparación de versiones, la acción de §3 en cada caso y el estado de §5. `python3 -I scripts/agent-examples.py --check` los comprueba contra una implementación de referencia.

## 7. Adopción

[Adopción por app](https://github.com/nu9ve/inner-core/blob/main/docs/adoption.md#nu9ve-agent-v1).

## 8. Decisiones

1. **Decidido (el usuario, 2026-11-22):** un solo agente por máquina, suyo. Lo instala su instalador o cualquier app que lo traiga, empezando por nüün. Gana la versión más nueva, y las apps comprueban y ofrecen en Ajustes.
2. **Abierta:** si el instalador propio es un paquete (`.pkg`) firmado y notarizado, o un ejecutable que se copia a sí mismo. Se decide con la firma de las apps.
3. **Abierta:** el nombre de la etiqueta del LaunchAgent usa el dominio `xyz.nu9ve`. Si las apps se firman con otro identificador de equipo, se cambia antes de la primera instalación real.
4. **Decidido (el usuario, 2026-11-29):** el agente se actualiza solo desde las apps, sin red, cuando una app instalada y firmada con un Team ID de la suite trae uno más nuevo (§3.1). Cuenta como oficial la firma de ese equipo, también la de desarrollo. Que las apps se actualicen solas, o que el agente busque versiones por internet, queda fuera.
