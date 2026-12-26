# Prácticas comunes de las apps

Estado: **guía** (2026-11-22). Reúne lo que varias apps ya hacen igual, leído en sus repos ese día. Es la sesión U8 del plan (documento retirado). No es un contrato y **no inventa reglas**: donde un contrato manda, enlaza a él, y donde las apps hacen cosas distintas, lo dice en «Diferencias» sin elegir. Si una app cambia cómo hace algo, cambia su fila aquí.

## 1. QA aislada

La regla es de [macos-app-v1 §10](../contracts/macos-app-v1.md#10-validación): la app tiene un modo de QA que no lee ni escribe datos, preferencias ni recientes de producción. Lo que tienen las apps hoy:

| App | Cómo se aísla | Dónde |
| --- | --- | --- |
| nüün | `NUUN_QA_ROOT` (y `NUUN_QA_SCRIPT`) | Motor y app |
| nove | `NOVE_QA_ROOT`, más `NOVE_QA_ENGINE`, `NOVE_QA_MCP_CONFIRM` y `NOVE_QA_TOAST_LOG` | `dev-mac.sh` abre la app con su biblioteca en `.qa/` |
| SoundBender | `SOUNDSHOP_QA_ROOT`, más `SOUNDSHOP_QA_SHELL`, `SOUNDSHOP_QA_KEEP` y `SOUNDSHOP_QA_EXPECT_OPEN` | App; las copias de QA son otro bundle id («SoundBender QA.app») |
| Stalker | `STALKER_QA_ROOT` (ruta absoluta), que hace de carpeta de inicio | README de Stalker |
| neuf | `NEUF_QA_SERVICE_HOME` y `NEUF_QA_ENGINE_MODE` | Sus scripts `qa_*.py` |
| kyu | Un argumento, `--qa-snapshot DIR`, con fixtures | STATUS de kyu |
| curado | Sólo en pruebas: `CURADO_TEST_DB` y `CURADO_TEST_DEVICE` | Pruebas de Rust |

Lo que comparten las que tienen variable: el nombre sigue `<APP>_QA_<COSA>`, y la carpeta reemplaza **toda** la raíz de datos de la app, no un archivo suelto. Los contratos de la suite siguen la misma forma para lo que es de la suite: `NU9VE_ENGINES_DIR` ([registro §1](../contracts/nu9ve-registry-v1.md#1-dónde)), `NU9VE_DEVICE_FILE` ([dispositivo §1](../contracts/nu9ve-device-v1.md#1-dónde)) y `NU9VE_QA_MCP_CONFIRM` ([MCP de la suite §5](suite-mcp.md#5-niveles-y-permiso-por-sesión)). En QA, una app no escribe en las carpetas de la suite de la persona.

**Diferencias:**
- **kyu** aísla con un argumento y no con una variable.
- **curado** sólo aísla en pruebas: su app no tiene modo de QA.
- **SoundBender** todavía usa el nombre viejo, `SOUNDSHOP_`.

## 2. Instalar en la Mac

Todas las apps se instalan con un script del repo, sin instalador, en la carpeta de aplicaciones del usuario para que Spotlight y Raycast las encuentren:

| App | Script | Destino | La versión anterior | La app abierta |
| --- | --- | --- | --- | --- |
| nüün | `scripts/install_media_app.py` | `~/Applications/nuun.app` (nombre ASCII, se muestra nüün) | Se guarda fuera de Aplicaciones, en `~/Library/Application Support/n-creator-utils/app-backups/`, para que los lanzadores no la indexen dos veces | — |
| curado | `scripts/install-local.ts` | `~/Applications` | Se aparta mientras se promueve la nueva y vuelve si algo falla | — |
| SoundBender | `scripts/install.sh` | `~/Applications` (`SOUNDBENDER_INSTALL_DIR` para otra) | Se aparta en una carpeta de preparación y vuelve si falla | Se cierra por bundle id; las copias de QA no se tocan |
| kyu | `scripts/install.sh` | `~/Applications` (`KYU_INSTALL_DIR`) | Se borra después de instalar | Nunca cierra un Kyū abierto |
| Stalker | `scripts/install.sh` | `~/Applications` (`STALKER_INSTALL_DIR`) | No se guarda: se copia encima | Se cierra por bundle id |
| nove | A mano | `/Applications/Nove.app` | Se respaldan antes **la app y su biblioteca**, en `~/Library/Application Support/nove-update-backups/<fecha>` | Se sustituye con la app cerrada |

Lo que comparten casi todas:
- **La copia nueva se prepara entera** (`ditto` o una copia de la carpeta) antes de tocar la instalada.
- **La instalada se cambia con un rename.** Si falla, vuelve la anterior.
- **Nunca se tocan los datos de la persona** al instalar.

nove es la única que además respalda la biblioteca, porque su versión de datos sube con la app.

**Diferencias:**
- Stalker no guarda la versión anterior.
- kyu la borra.
- nove instala en `/Applications` en vez de `~/Applications`, y a mano.

### 2.1 Firmar y notarizar

nüün (`install_media_app.py` y `build_media_app.py`), nove (`package-macos.py`) y Stalker (`build-app.sh`) repetían lo mismo con pequeñas diferencias. Desde el 2026-11-27 está en [`scripts/nu9ve_sign.py`](../scripts/nu9ve_sign.py), con sus pruebas en `scripts/test-nu9ve-sign.py`: biblioteca estándar y Python 3.9, para correr la copia fijada con el Python del sistema.

- **Identidad, en este orden:** `--ad-hoc`; la de la app (`STALKER_SIGNING_IDENTITY`, `NOVE_SIGN_IDENTITY`…, que la app pasa como `--identity`); `NU9VE_SIGN_IDENTITY`; la única «Apple Development» válida del llavero, o la única «Developer ID Application» con `--distribution`; y si no, ad hoc. Dos candidatas son ambiguas: firma ad hoc y lo dice. Con ad hoc, macOS pide otra vez los permisos (pantalla, micrófono, discos) en cada build.
- **El log nunca lleva el nombre del certificado**, que trae el de la persona: sólo el principio de su SHA-1.
- **De dentro hacia fuera:** cada Mach-O de las carpetas `--nested` (el runtime de Python de nüün), los más profundos primero; después cada `--inner` en el orden dado (motor, ayudantes, el agente); al final la app, la única con `--entitlements`. Siempre con runtime endurecido (`--options runtime`). El sello de tiempo seguro, sólo con `--distribution`, porque necesita red. Después, `codesign --verify --deep --strict`.
- **Requisito por equipo** (`--team-requirement <ruta>`, desde el 2026-11-29): firma otra vez esa pieza (una `--inner`, o `.` para la app) con `designated => identifier "<su identificador>" and anchor apple generic and certificate leaf[subject.OU] = "<su equipo>"`. El requisito por omisión de `codesign` fija el nombre del certificado, y el llavero y los permisos del sistema confían en el código por ese requisito: con él vuelven a preguntar al renovar el certificado, al firmar en otra Mac con otro Apple Development o al pasar a Developer ID. Con el del equipo no, después de una última aprobación al cambiarlo. Lo lleva el agente `nu9ve` (`xyz.nu9ve.agent`), que guarda la clave del dispositivo en el llavero, en cada bundle que lo trae ([agente §3.2](../contracts/nu9ve-agent-v1.md)). Con ad hoc no hay equipo y queda el de siempre.
- **Notarizar** (`notarize --profile <perfil de notarytool>`): rechaza una app que no esté firmada con Developer ID, la comprime con `ditto` en una carpeta temporal, la manda con `notarytool submit --wait`, engrapa el ticket con `stapler` y la evalúa con `spctl`.

```bash
python3 -I vendor/nu9ve-core/scripts/nu9ve_sign.py sign dist/App.app --identity "$APP_SIGNING_IDENTITY" \
    --inner Contents/Helpers/app-engine --entitlements packaging/App.entitlements
python3 -I vendor/nu9ve-core/scripts/nu9ve_sign.py notarize dist/App.app --profile app-notary
```

Cada app lo adopta en su sesión, en un cambio propio, y comprueba que su build instalada conserva los permisos con la misma identidad.

Cómo firma cada app de Mac hoy (releído el 2026-12-14):

| App | Firma | Su variable de identidad | El agente en el bundle | Fecha de build (`Nu9veBuildDate`) | Release |
| --- | --- | --- | --- | --- | --- |
| SoundBender | `nu9ve_sign.py` en `package-app.sh` | `SOUNDBENDER_SIGN_IDENTITY` | No | Sí, con `Nu9veBuildID` | `scripts/release.sh` sobre `nu9ve_sign.py release`; sin publicar, espera el Developer ID |
| Stalker | `nu9ve_sign.py` en `build-app.sh`, con requisito por equipo en el agente | `STALKER_SIGNING_IDENTITY` | `Contents/MacOS/nu9ve` | Sí | No |
| nüün | `nu9ve_sign` importado en `build_media_app.py` | — (`NU9VE_SIGN_IDENTITY`) | `Contents/Resources/backend/nu9ve` | Sí | No |
| nove | `nu9ve_sign.py` en `package-macos.py`; notariza con `--notary-profile` | `NOVE_SIGN_IDENTITY` | No | No | No (sin `.dmg` ni `.zip`) |
| kyu | `nu9ve_sign.py` en `package-app.sh` | `KYU_SIGN_IDENTITY` | No | Sí | No |
| jiu | `nu9ve_sign.py` en `package-app.sh` | `JIU_SIGN_IDENTITY` | No | Sí | No |
| neuf | `nu9ve_sign.py` en `install.sh` | — (`NU9VE_SIGN_IDENTITY`) | No | No | No |
| curado | `nu9ve_sign.py` en `sign-local.ts` (Tauri) | `CURADO_SIGNING_IDENTITY` | `Contents/Helpers/nu9ve` | Sí, con `Nu9veBuildID` | `bun run desktop:release` sobre `nu9ve_sign.py release`, publicada con `nu9ve_release.py`; Windows tiene el suyo |
| Fractos | Xcode, firma manual con Apple Development | — | No | Sí | No |

Sólo curado se ha publicado con Developer ID. De las tres que traen el agente, cada una en una carpeta distinta, curado lo ofrece al primer uso; Stalker y nüün, sólo en Ajustes.

### 2.2 Publicar una release

Una release es la `.app` que la persona descarga: firmada con Developer ID, notarizada y engrapada, en un `.dmg` (o un `.zip`), con su `sha256` y un manifiesto que lee la página de descargas. La pasada es `release` de [`nu9ve_sign.py`](../scripts/nu9ve_sign.py), sobre una `.app` ya construida: no compila ni sabe de qué app se trata.

**Lo que hace el usuario una vez** (cuenta y llaves; nada de esto entra en un repo):

1. **Contratar el Apple Developer Program** (developer.apple.com, cuota anual), con la cuenta de la persona o de una organización. El equipo (`TeamIdentifier`, diez caracteres) es el mismo que ya firma con Apple Development.
2. **Crear el certificado «Developer ID Application»**: Xcode → Ajustes → Cuentas → Administrar certificados → `+` → Developer ID Application (sólo lo puede crear la persona titular de la cuenta). Queda en el llavero de inicio de sesión con su llave privada. Comprobarlo con `python3 -I scripts/nu9ve_sign.py identity --distribution`: debe dar un SHA-1, no `-`. **Respaldar** el certificado con su llave (`.p12` exportado desde Acceso a Llaveros) en el gestor de contraseñas: si se pierde, hay que pedir otro, y las builds firmadas siguen valiendo.
3. **Guardar el perfil de notarización** en el llavero, una vez por Mac, con una contraseña de app de appleid.apple.com:
   ```bash
   xcrun notarytool store-credentials nu9ve-notary --apple-id <correo> --team-id <equipo>
   ```
   El perfil (`nu9ve-notary`, u otro nombre) es lo único que las apps reciben; la contraseña no sale del llavero. Un perfil sirve a todas las apps del mismo equipo.
4. **Crear la llave real de licencias**, para las apps de pago, con el emisor de licencias de la suite (`nu9ve-license-issuer keygen --key-id <año>-1`), que la guarda en el llavero e imprime la línea `<key_id> <llave pública>`. Esa línea es la que trae cada app de pago; ninguna release trae una llave `test-`. Respaldar el secreto en el gestor de contraseñas.

**Lo que hace cada app por release** (en su sesión, con su script):

1. **Subir la versión** (`CFBundleShortVersionString`) y construir como siempre, con la fecha de build estampada en `Nu9veBuildDate` (ISO 8601, como la lee `AppIdentity`). Sin esa fecha la release se niega: es la que una licencia compara con `updates_until`.
2. **Correr el gate** de la app (§3).
3. **La pasada de release**, con las mismas `--inner`, `--nested`, `--entitlements` y `--team-requirement` con que firma al instalar:
   ```bash
   python3 -I vendor/nu9ve-core/scripts/nu9ve_sign.py release dist/App.app --product app \
       --identity "$APP_SIGNING_IDENTITY" --profile nu9ve-notary --out releases \
       --inner Contents/Helpers/app-engine --inner Contents/MacOS/nu9ve \
       --team-requirement Contents/MacOS/nu9ve --entitlements packaging/App.entitlements
   ```
   Elige la única «Developer ID Application» del llavero si la app no pasa `--identity`, y se niega con ad hoc. Firma con sello de tiempo, notariza y engrapa la app; la empaqueta en `App-<versión>.dmg` con un enlace a Aplicaciones, firma ese `.dmg`, lo notariza y lo engrapa también (es lo que se descarga). Con `--format zip`, un `.zip` de `ditto` de la app engrapada. Al lado deja `App-<versión>.dmg.sha256` y, al final, el manifiesto `<producto>-<versión>-macos.json`.
4. **Probar la descarga** en otra cuenta o Mac: abrir el `.dmg`, arrastrar la app y abrirla sin aviso de Gatekeeper.
5. **Subir el archivo, su `sha256` y el manifiesto** ([abajo](#publicar-una-app-abierta)), y anotar la release en la bitácora de la app.

Nunca sobrescribe: si en `--out` ya está esa versión (el archivo, su `sha256` o el manifiesto), se niega antes de firmar. Las releases anteriores se quedan donde estaban; `--out` vive fuera de git (`releases/` en el `.gitignore` de la app). Si algo falla al empaquetar o notarizar el `.dmg`, lo borra y no escribe el manifiesto: un manifiesto presente quiere decir una release completa.

El manifiesto:

```json
{
  "manifest": 1,
  "product": "app",
  "version": "1.2.0",
  "build": "42",
  "bundle_id": "xyz.nu9ve.app",
  "build_date": "2026-12-14",
  "built_at": "2026-12-14T09:30:00Z",
  "build_id": "abc1234",
  "platform": "macos",
  "arch": "arm64",
  "minimum_system": "14.0",
  "file": "App-1.2.0.dmg",
  "size": 48123904,
  "sha256": "…",
  "signature": "public",
  "notarized": true
}
```

- `product` es la clave del producto con que se emiten sus licencias (minúsculas, cifras y guiones).
- `build_date` es el día de `Nu9veBuildDate`, `AAAA-MM-DD`: una licencia cubre esta build si su `updates_until` es ese día o posterior. La página de descargas lo usa para decir qué licencias la abren.
- `built_at` y `build_id` son los de `Info.plist` sin tocar; `build_id` y `minimum_system` son `null` si la app no los trae.
- `platform` es `macos` o `windows`, y `arch`, `arm64`, `x64` o `universal` (en la Mac, leída del ejecutable).
- `signature` es `public` (Developer ID, o una autoridad que Windows reconoce), `development` (un certificado propio) o `none`. `notarized` es sólo de la Mac.
- `manifest` sube si un campo cambia de sentido; uno nuevo no lo sube.

**En Windows,** el `release.ps1` común deja `<App>Setup-<versión>-windows-x64.exe`, el Setup con el paquete dentro, o `<App>-<versión>-windows-x64.zip` si el Setup de la app es una carpeta, con su `sha256` y su manifiesto ([scripts de Windows](../windows/README.md#scripts-de-windows-scriptswindows)). La versión es la de la Mac: la cuarta cifra del MSIX sólo va en `build`. Una app con otro instalador escribe los dos con `nu9ve_release.py windows <archivo> --product app --version 1.2.0 --signature …`.

#### La ventana del `.dmg`

Sin más, el `.dmg` abre una ventana blanca con la app y Aplicaciones. Con `--window <carpeta>`, `release` le pone la imagen de la app: es lo que en la Mac corresponde al Setup con identidad de Windows ([`Nu9ve.Stage`](../windows/README.md#escena-de-un-setup-nu9vestage)). macOS sólo admite ahí una imagen quieta y los dos íconos: sin animación, música ni botones, así que la identidad va en el dibujo.

La carpeta lleva `window.json` y su PNG al doble de tamaño; [`nu9ve_dmg.py`](../scripts/nu9ve_dmg.py) dice los campos. La app fija ese script junto a `nu9ve_sign.py`.

- **Los dos lugares se entienden solos:** dónde está la app, dónde se suelta y el camino entre los dos, con una línea que lo diga.
- **Los nombres los escribe el Finder,** en negro o en blanco según la apariencia de la persona. Debajo de cada uno va un tono medio liso; se niega por debajo de 3:1 con cualquiera de los dos.
- **Nada importante en los últimos 64 puntos:** quien tiene visibles las barras de pestañas y de estado del Finder no los ve.
- **El dibujo sale de un script** de la app, con sus colores y su letra, como los íconos.

Para verla sin firmar ni notarizar: `nu9ve_dmg.py App.app prueba.dmg --window carpeta`. No abre el Finder ni pide permisos.

#### Publicar una app abierta

Sus releases viven en GitHub, en su repo público, con el tag `v<versión>`. Las sube [`nu9ve_release.py`](../scripts/nu9ve_release.py) con `gh`, que cada máquina deja con sesión una vez (`gh auth login`, a mano). Cada máquina construye desde el mismo commit, ya subido, y suma lo suyo a un solo borrador, que nadie más ve:

```bash
python3 -I vendor/nu9ve-core/scripts/nu9ve_release.py upload --repo owner/app releases/app-1.2.0-macos.json --notes-file notas.md
```

En el PC es lo mismo con `py -3 -I` y el manifiesto de `dist\windows\release\`. Después, en la Mac, `check` baja lo que GitHub guarda y lo comprueba, y `publish` hace lo mismo y lo vuelve público:

```bash
python3 -I vendor/nu9ve-core/scripts/nu9ve_release.py publish --repo owner/app --version 1.2.0 --platform macos --platform windows
```

- Se nombran las plataformas que debe traer, ni una más ni una menos: así no sale una a medias por olvido.
- Se niega si el repo es privado, si faltan notas, si un archivo no es el de su manifiesto, si la build es de otro commit, si Gatekeeper no acepta el de la Mac o si el de Windows no lleva firma pública.
- Una release ya pública sólo recibe otra plataforma con `upload --published`, porque sus archivos quedan públicos al momento. Un archivo que ya está no se cambia sin `--replace`.

Publicar es un paso aparte y siempre a pedido de quien publica la app. Una app de pago no pasa por aquí.

## 3. El gate local

Decisión del usuario del 2026-11-16 (CI sólo a mano): **el CI no corre en cada push**. Las pruebas se corren en local antes de cada commit, con un solo comando por repo:

| App | Gate | Incluye `sync-core.sh --check` |
| --- | --- | --- |
| kyu | `scripts/validate.sh`: Rust (formato, lint y pruebas), el framework del motor y Swift | Sí, primero |
| SoundBender | `scripts/validate.sh`: motor en Rust (formato, lints, dorados), Swift; `cargo-deny` si está instalado | Sí, primero |
| Stalker | `scripts/check.sh` | Sí |
| curado | `bun run check` (TypeScript y pruebas), `bun run check:rust` y `bun run core:check` | Sí, como comando propio |
| nüün | Su gate de motor y app, con dorados de Python y Rust | Sí |
| core | `scripts/check-swift.sh`, `scripts/check-ts.sh`, `scripts/test-sync-core.sh`, el workspace de Rust y los `--check` de los ejemplos | — |

Lo que comparten:
- **Un comando por repo** que corre todo lo que el repo prueba.
- **`sync-core.sh --check`,** en el gate o al lado.
- **Rust con `clippy -D warnings`** y el toolchain del CI de cada repo, por su ruta.
- **Un fallo ajeno al cambio** se reporta y no se arregla en el mismo commit.

## 4. Lo compartido y su copia

Las reglas son las de [AGENTS](../AGENTS.md) y cómo se comparte (documento retirado). Aquí, sólo cómo las cumplen las apps:

- **Fijar el core es un commit propio,** sin mezclar con otro trabajo. nüün y Clipper lo titulan «Fijar nu9ve/core en `<hash>`», y nove «Core fijado en `<hash>`».
- **La copia no se edita.** Si algo compartido falla, el arreglo va al core y la app vuelve a fijar.
- **Mudar una pieza al core:** el core recibe la pieza con su prueba, en un commit que dice qué pieza y si rompe algo, y el estado al día. La app de origen deja el enlace y fija la primera copia en el mismo paso (así se hizo con `nu9ve-json`, `NuMacShell`, `nu9ve-volumes` y `nu9ve-midi`).
- **Sin bitácora en el core:** el estado de hoy en estado y la historia en git. curado y SoundBender llevan su propio `docs/CHANGELOG.md`.
- **Capas de ajustes: suite → app → perfil** (decisión del usuario, 2026-11-27). El core da el valor de la suite; una app lo sobrescribe para sí; un perfil de la persona lo sobrescribe dentro de esa app. Cada capa escribe sólo su archivo o su clave, como `controllers/suite.json` y `controllers/<perfil>/<app>.json` ([surface §6](../contracts/nu9ve-surface-v1.md#6-mapas-por-aparato-app-modo-y-perfil)).
- **Lenguaje** (la misma decisión): la lógica que también necesita Windows va en Rust, una vez; lo propio del sistema va nativo en cada app. Si una pieza tiene versiones por lenguaje (`Nu9veMIDI`, `Nu9veRecording`), comparten vectores, y una versión que escribe un archivo compartido entre apps no escribe hasta pasar los mismos ejemplos que el crate. Ante la duda, lo más eficiente, robusto y confiable.

## 5. Al cerrar una sesión

Lo hacen las sesiones de las apps: un informe que la sesión del core pueda integrar. Lleva:
- los commits, con su repo y su hash;
- qué se verificó y con qué comando;
- qué falló y si ya fallaba antes;
- las decisiones tomadas o abiertas;
- qué falta.

La sesión del core lo comprueba en el repo de la app. Por ejemplo, revisa los marcadores y los índices sobre los discos con la referencia del core.

## 6. Lo que hacen algunas apps y conviene replicar

Releído en los repos el 2026-11-28. Cada práctica, con quién ya la tiene; la última columna dice a quién le falta. Ninguna es una regla nueva: son las que ya funcionan en una app.

| Práctica | Ya la tienen | Falta en |
| --- | --- | --- |
| `vendor/nu9ve-core/** -text` en `.gitattributes` ([README](../README.md#cómo-lo-usa-una-app)) | neuf; nüün y curado fuerzan LF en todo el repo | Clipper, kyu, SoundBender, Stalker y Fractos; nove pasa de `text eol=lf` a `-text` |
| Un gate local de un comando que corre `--check` (§3) | kyu y SoundBender (`scripts/validate.sh`), Stalker (`scripts/check.sh`), Fractos (`scripts/verify-packages.sh`) | Clipper, nove y nüün (está en su CI, no en un script); neuf (lo corre al construir); curado (repartido en varios comandos) |
| Firmar con `scripts/nu9ve_sign.py` (§2.1) | SoundBender, Stalker, nüün, nove, kyu, jiu, neuf y curado | Fractos (firma con Xcode) |
| Publicar con `nu9ve_sign.py release` y estampar `Nu9veBuildDate` (§2.2) | curado; SoundBender (lista, sin publicar); la fecha, también Stalker, nüün, kyu, jiu y Fractos | Las demás |
| Guardar la build anterior al instalar (§2) | nüün, Fractos | kyu (la borra), Stalker (copia encima), nove (a mano), Clipper (sin instalador) |
| QA por `<APP>_QA_ROOT` (§1) | nüün, nove, Stalker, neuf | curado (sólo propuesto), kyu (un argumento), Clipper (raíces sueltas), Fractos (`MAC_QA_*`); SoundBender usa el nombre viejo `SOUNDSHOP_` |
| Comprobar que no falte ninguna cadena traducida (`scripts/check_localization.py`) | nüün | curado, nove y SoundBender, que tienen interfaz en dos idiomas |
| Comprobar los enlaces de los documentos sin red | SoundBender (`scripts/check-docs.py` en `validate.sh`), Fractos (`scripts/verify-docs.sh`) | Todas las demás |
| Registro de decisiones | curado (`DECISIONS.md`), SoundBender (`docs/decisions/`), nove (`docs/decisions.md`) | Clipper, neuf y Stalker; kyu, nüün y Fractos lo tienen a medias |
| Certificado de desarrollo estable, para que los permisos de macOS (micrófono, pantalla) sigan entre builds | Stalker (`scripts/create-dev-certificate.sh`) | Las que piden permisos: nüün, nove, Fractos |
| Fijar el motor de otra app por commit y comprobarlo | neuf (`engine.lock.json`, `check-engine.py`) | Kyū y Stalker, cuando fijen el motor de nüün |
| `cargo deny` con el `deny.toml` del core en el gate | SoundBender (`validate.sh`) | Las demás con Rust: nüün, Clipper, nove, curado |
| Respaldar la base antes de migrarla, y una copia diaria con `VACUUM INTO` | kyu (su decisión 9) | Las que migran una base SQLite: nüün, nove, Clipper |
| `sys.dont_write_bytecode` para no dejar `__pycache__` dentro de `vendor/` | Clipper, nove y nüün | Las que corren Python de la copia |
| Tipos de sesión (diseño, plan, aplicación, laboratorio, cierre) y una build por tanda | nove | Conviene leerlo antes de copiarlo: sirve en las apps con muchas sesiones a la vez |

Dónde están hoy, app por app:

| App | QA | Respaldo | Gate | Decisiones | Localización | Dorados | Firma | Windows | `-text` |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Clipper | Parcial | No | Parcial | No | No | Sí | No | No | No |
| curado | No | Parcial | Parcial | Sí | Parcial | Parcial | Sí | Sí | Parcial |
| nove | Sí | Parcial | Parcial | Sí | No | Parcial | Sí | Sí | Parcial |
| neuf | Sí | Parcial | Parcial | No | No | No | Sí | No | Sí |
| kyu | Parcial | No | Sí | Parcial | No | No | Sí | No | No |
| SoundBender | Sí | Parcial | Sí | Sí | No | Sí | Sí | No | No |
| Stalker | Sí | No | Sí | No | No | Parcial | Sí | No | No |
| nüün | Sí | Sí | Parcial | Parcial | Sí | Sí | Sí | Sí | Parcial |
| Fractos | Parcial | Sí | Sí | Parcial | No | Parcial | No | No | No |

El CI está a mano en todas. nüün conserva un `.gitlab-ci.yml` sin remoto que no corre: conviene borrarlo para que nadie lo tome por el gate.

## 7. Apps con controlador

Lo que aprendió nüün en E2 (efectos en el controlador (documento retirado)) al ser cliente de [`nu9ve-surface-v1`](../contracts/nu9ve-surface-v1.md) con el agente 0.5.0 y el Launchpad Pro, pedido por el usuario el 2026-11-30 para Stalker, SoundBender y las que vengan. El contrato dice qué se manda; esto, cómo lo hace bien una app.

- **La vida del aparato es la de [surface §7.1](../contracts/nu9ve-surface-v1.md#71-la-vida-del-aparato)**, con o sin agente: abrir con `init` y todo apagado, redibujar al volver al frente, soltarlo cuando aparece el agente, `blackout` como último mensaje en modo directo, y las señales `SIGTERM` y `SIGINT` por el mismo camino que salir del menú (la señal sólo marca una bandera).
- **Al salir, apagar y esperar antes del `bye`.** Acciones a `off`, efectos fuera, unos 350 ms y `bye`: `SurfaceClient.leave(after:then:)` de `Nu9veSurface`, o `Client::leave(LEAVE_DELAY)` de [`nu9ve-surface`](../rust/nu9ve-surface/README.md) en Rust. En `applicationShouldTerminate`, `surface.leave { NSApp.reply(toApplicationShouldTerminate: true) }` y `return .terminateLater`. Desde la 0.5.1 el agente también apaga el aparato al irse la última app, pero así la app no depende de eso y otra app que siga conectada no hereda sus luces.
- **La ventana cerrada, minimizada u oculta cuenta como «fuera» si sin ventana las acciones no sirven** (nüün). La app apaga lo suyo (`off` y `stopAllEffects`) y lo vuelve a poner al volver. Escuchar `NSWindow.willCloseNotification`, `didMiniaturizeNotification` y `didDeminiaturizeNotification`, y `NSApplication.didHideNotification` y `didUnhideNotification`; `didBecomeActive` sigue siendo el `focus` (§5). Una app cuyas acciones siguen sirviendo sin ventana (un reproductor que sigue sonando desde la bandeja) deja sus luces. En los dos casos esconder no es salir: la conexión sigue abierta ([surface §7.1](../contracts/nu9ve-surface-v1.md#71-la-vida-del-aparato)).
- **Un registro `controller` por app.** `Logger(subsystem: <id de la app>, category: "controller")` con el modo de la superficie (`agent`, `waiting`, `direct`), la página, los aparatos con su `modeOK`, cada cambio de pantalla y cada pulsación con su estado. Con él se vio en nüün que llegaba la conexión pero no el `welcome` (el agente trabado). Se lee con `log stream --predicate 'category == "controller"'`.
- **Pruebas con un agente falso, nunca con CoreMIDI real.** `FakeAgent` de `Nu9veSurfaceTesting` (target de ayuda en `swift/`), o en Rust un `UnixListener` (en Windows, un `nu9ve_ipc::pipe::StreamServer` y su archivo) como en `rust/nu9ve-surface/tests/client.rs`, escucha en un `runtime/surface` temporal; la app se prueba con su controlador en `opensMIDI: false` (o lo que tenga para no abrir CoreMIDI). Abrir CoreMIDI en una prueba toca el aparato de la persona y puede pisar al agente. Las pruebas de CoreMIDI de verdad son del core (`nu9ve-midi`, con puertos virtuales).
- **En las pruebas, esperar «contiene», no «el último efecto».** El orden de los mensajes varía (estados, efectos y `focus` salen por caminos distintos): esperar con un plazo (`eventually`) a que lo enviado contenga lo esperado, nunca a que el último mensaje sea uno dado. En nüün dos esperas por tiempo eran frágiles y se pasaron a `eventually`.
- **Firmar siempre con la identidad del equipo.** Una build ad hoc (por ejemplo, olvidar `--identity`) hace que macOS vuelva a pedir permisos y el llavero vuelva a preguntar ([§2.1](#21-firmar-y-notarizar)). Si una build salió ad hoc, se reinstala firmada.

Quién lo tiene hoy: nüün, todo (en su copia, con su `CatchupSurface.leave` y su `FakeAgent`; pasa a los del core al volver a fijarlo). Stalker y SoundBender, ninguno todavía.

## 8. Mantener esta guía

Una fila cambia cuando cambia lo que hace la app, y su commit. Si una diferencia de las de arriba se vuelve un problema, la solución es una regla en un contrato (que sube de versión si rompe), no un cambio aquí.
