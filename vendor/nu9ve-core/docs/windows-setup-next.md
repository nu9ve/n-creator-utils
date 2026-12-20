# Setup con identidad en Windows: lo que repiten las apps

Propuesta (2026-12-20), sin código en el core todavía. Hoy hay dos Setups propios según [windows-app-v1 §9](../contracts/windows-app-v1.md#instalador-con-identidad): `NuunSetup.exe` (nüün, `native/windows/Nuun.Setup`) y `NoveSetup.exe` (nove, `apps/windows/Nove.Setup`, en `main` desde `7bd6166`). Del core ya usan `InstallerArguments`, `InstallerExit` y, nüün, `WindowShapes.SdCard` (`Nu9ve.Core.Portable/Shell/Installer.cs`). Lo demás está copiado de nüün a nove con cambios mínimos, así que pertenece aquí.

| Pieza | Hoy en | Propuesta | Por qué |
| --- | --- | --- | --- |
| Instalar con `PackageManager.AddPackageByUriAsync` y porcentaje, cancelar, `InstallResult(Code, Message, HResult)` | `Installer.cs` de cada app | `Nu9ve.WinUI/Setup/PackageInstaller.cs` | Igual en las dos salvo los textos; el texto de éxito lo pasa la app |
| Errores en palabras por HRESULT (`0x800B0109`, `0x80073CFB`, `0x80073D02`, `0x80073CF3`…) | `Installer.Explain` (nüün), `SetupTexts.Explain` (nove) | `Nu9ve.Core.Portable/Shell/InstallerErrors.cs`, con el nombre de la app y el script de confianza como parámetros | Puro y probable; las dos tablas ya divergen (nove añade `0x80073CF9` y `0x80070005`) |
| Confiar el certificado de desarrollo con UAC sólo en ese paso (`runas` → `Import-Certificate` a `LocalMachine\TrustedPeople`) y `CertificateBeside` | copiado | `PackageInstaller.TrustAsync(cer)` | Es la parte sensible: una sola versión revisada |
| Identidad del paquete leída de `AppxManifest.xml` dentro del `.msix`, y comparación con la instalada (`FindPackagesForUser`) | sólo nove (`SetupPackage`, `VersionLine`) | `Nu9ve.Core.Portable/Shell/PackageIdentity.cs` + consulta en WinUI | El Setup debe decir la versión real antes de instalar, no la del nombre del archivo, y avisar de la misma o una más vieja |
| Ventana con forma: `CreatePolygonRgn` + `SetWindowRgn`, arrastre con `InputNonClientPointerSource`, − × propios | `SetupWindow` de cada app | `Nu9ve.WinUI/ShapedWindow.cs`: `Apply(window, points, captionRects)` | Mismo código; la forma la da la app (`WindowShapes`) |
| **Quitar el borde de Windows 11**: `DwmSetWindowAttribute(DWMWA_BORDER_COLOR = DWMWA_COLOR_NONE)` y `DWMWA_WINDOW_CORNER_PREFERENCE = DONOTROUND` | sólo nove | En `ShapedWindow.Apply` | Sin esto DWM dibuja un borde de 1 px redondeado en el rectángulo de la ventana, fuera de la región (visto en nove el 2026-12-20; nüün probablemente lo tiene) |
| `--demo` (no tomar el paquete de la carpeta) y rechazo de palabras desconocidas / opciones sin valor | sólo nove (`SetupArguments`) | En `InstallerArguments.Parse`/`Problem` | Hoy `--quiet --bogus` con un paquete al lado instalaría; y no hay forma de ver la demostración junto a un paquete |
| `--quiet` sin escribir archivos: la salida va a la consola heredada (`AttachConsole(-1)` o los streams redirigidos) | nove; nüün escribe `last-setup.txt` | Ayudante en `Nu9ve.WinUI` | Contrato: «sin paquete no escribe nada»; un argumento inválido tampoco debería |
| Vista previa de skins sin guardar | nove reinstala el tema apuntando `Storage` a una carpeta que no existe | `ThemeService.Preview(preferences)` que recalcula sin `Storage.Write` | `Update` guarda `theme.json`; un Setup no debe escribir preferencias. El rodeo de nove funciona pero es frágil |
| Música opcional sintetizada (sin archivos), en silencio al abrir y con botón siempre visible | nove (`SetupTune`, `SetupSound` con `MediaPlayer`) | Quizá `Nu9ve.Core.Portable/Sound/Tune.cs` (render a WAV) si otra app la quiere | nu9ve-theme-v1 §12 aplicado a un Setup |

Formas de cada app, en `WindowShapes`: `SdCard` (nüün) y, si se acepta, `Sail(rig)` de nove (vela mayor y foque sobre el cuerpo y el casco que se estrecha abajo, del ícono de `make-icons.ps1`; hoy `Nove.Core.Setup.SetupShape`, con `IsSimple` y pruebas).

Pendiente de decidir: si `ShapedWindow` y `PackageInstaller` van en `Nu9ve.WinUI` o en un `Nu9ve.Setup` aparte (sólo lo enlaza el ejecutable del Setup, no la app). Recomendación: `Nu9ve.WinUI/Setup/`, porque las apps ya lo referencian y `sync-core.sh` no cambia.

Sin probar en ninguna de las dos: instalación real con un paquete firmado, el paso de confianza con UAC, Narrador escuchado y alto contraste.
