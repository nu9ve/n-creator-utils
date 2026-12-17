# Documentation map

| Need | Read |
| --- | --- |
| Understand the product in a few minutes | [CONTEXT](CONTEXT.md) |
| Know what works today, per area | [STATUS](STATUS.md); history in the status logs [to 8 Nov](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-10-25_2026-11-08.md) and [9–29 Nov](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md) |
| Pick the next task | [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md) |
| Install, run, register disks and debug | [Operations](operations.md) |
| Change code or resume another session | [Development](development.md), root [AGENTS](../AGENTS.md) |
| Assess a distribution build | [Release gates](release.md) |
| Open the repo: license, contributions, what is still personal or private | [Abrir nüün](open-source.md) |
| Understand the three-mode nüün window | [Window flow/limits](features/nuun-window.md) |
| Review the final local artifact / manual acceptance | [2026-10-26 closeout](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/2026-10-26-local.md) |
| Close the product loop: navigation, project lifecycle, per-type flows, recipes | [Product flows](features/product-flows.md) (proposal) |
| Understand what fills the disks and what is safe to free | [Storage map](features/storage-map.md) |
| Evolve dashboard/launcher | [Feature backlog](features/dashboard-launcher.md) |
| Latest UX review: Inicio, development status, Projects | [UX review 2026-12-17](features/ux-review-2026-12-17.md) |
| See and sync code repositories from nüün | [Code projects](features/code-projects.md) (proposal) |
| Improve app shell, flows, performance, i18n, platforms | [App review 2026-10](features/app-review-2026-10.md) |
| Change a cross-app boundary | [Contracts index](contracts/README.md) |
| Build or review a native Mac app: title bar, menus, About, documents, distribution | [macOS app contract](../vendor/nu9ve-core/contracts/macos-app-v1.md) |
| Shared look across nu9ve apps: color roles, Appearance settings, skins, per-app identity | [Visual theme contract](../vendor/nu9ve-core/contracts/nu9ve-theme-v1.md) (proposal) |
| Keyboard-first interaction: shortcut catalog, key badges and modifier layers, context help, ⌘/ panel | [Interaction contract](../vendor/nu9ve-core/contracts/nu9ve-interaction-v1.md) (proposal) |
| Build or review a native Windows app sharing an engine with its Mac app | [Windows app contract](../vendor/nu9ve-core/contracts/windows-app-v1.md) (proposal) |
| Build a Windows app on the suite base; Windows lessons from nove, curado and nüün; nüün's Windows maqueta | [Windows in the suite](../vendor/nu9ve-core/docs/platforms/windows.md), [native/windows](../native/windows/README.md) |
| Add or review an app's MCP server: tiers (read, show, edit, act), per-session permission, untrusted data, per-app status | [MCP contract](../vendor/nu9ve-core/contracts/nu9ve-mcp-v1.md) (proposal) |
| Decide whether to move the media engine to Rust: measurements, gains, risks, migration path, shared crates | [Rust engine analysis](platforms/rust-engine.md) |
| See every nu9ve app, what it is for, its platforms, shared flows/contracts and package candidates | [Suite map](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md) |
| Read the 2026-11-10 suite audit: prioritized findings on OS practices, standards, engine, cross-repo drift | [Fable audit](https://github.com/nu9ve/core-history/blob/29daad8/docs/audits/fable-audit-2026-11-10.md) (read-only audit, proposes) |
| Hand an audit finding to another session as a self-contained task | [Session briefs](https://github.com/nu9ve/core-history/blob/29daad8/docs/audits/session-briefs-2026-11-10.md) |
| Translate a system feature between macOS, Windows and Linux; OS features the suite does not use yet; naming/path convention; `nu9ve://` links | [OS integration](https://github.com/nu9ve/inner-core/blob/main/docs/platforms/os-integration.md) (proposal) |
| Plan Linux: engine backend, UI decision, packaging and distro matrix | [Linux in the suite](https://github.com/nu9ve/inner-core/blob/main/docs/platforms/linux.md) (proposal) |
| Decide where shared code and contracts live, how each app consumes them and how versions are coordinated | [Sharing across repos](https://github.com/nu9ve/core-history/blob/29daad8/docs/suite-sharing.md) (decided 2026-11-11: pinned copies; repo named `nu9ve/core` on 2026-11-16) |
| See what the apps already share, what moves next, and what stays in nüün | [Adoption plan](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md), [file inventory](https://github.com/nu9ve/core-history/blob/29daad8/docs/suite-split.md) |
| Decide whether the suite needs a browser: Brave bridge, recording "stage", engine options, Arc's end, Stalker/Clipper/MCP coordination | [Suite browser](https://github.com/nu9ve/inner-core/blob/main/docs/suite-browser.md) (proposal, nothing built) |
| OS notifications for any suite app: engine outbox, exact-object click, defaults, limits, urgency, sound; nove on Windows as the base | [Notifications contract](../vendor/nu9ve-core/contracts/nu9ve-notifications-v1.md) (proposal) |
| Shared interface sounds per skin, sourced from Fractos' v2 sound engine | [Theme sound contract](../vendor/nu9ve-core/contracts/nu9ve-sound-v1.md) (proposal) |
| Decide what audio code the apps share (I/O, DSP, loudness, music analysis, stems) and what each keeps; SoundBender's portable engine | [Audio in the suite](https://github.com/nu9ve/inner-core/blob/main/docs/platforms/audio.md) (proposal, 2026-11-16) |
| Review storage architecture and intended UX | [Architecture](media-architecture.md), [experience](media-experience.md) |
| Understand original requirements and legacy failures | [Audit](media-audit.md), [legacy importing](importing.md), [historical flow review](file-workflows.md) |
| Configure older downloads/stems/importer | [Configuration](configuration.md), [commands](commands.md) |
| Resume the current Sony/two-multicam acceptance | [Expected flow and pending evidence](sony-validation.md#aceptación-acompañada-sony-y-dos-multicams--2026-11-06) |
| Run a Sony hardware trial | [Sony validation](sony-validation.md) |

Suite contracts, the suite map, platform guides and the 2026-11-10 audit live in `nu9ve/core` since 2026-11-16. This repo carries a pinned copy in [vendor/nu9ve-core](../vendor/nu9ve-core/SOURCE): read it here, edit it there, then run `vendor/nu9ve-core/scripts/sync-core.sh --source <checkout del core>` (el que busca `sync-core.sh`: `NU9VE_CORE_REPO`, `../core` o `~/code/ai/core`). The gate checks it with `vendor/nu9ve-core/scripts/sync-core.sh --check`. The old paths under `docs/` keep a one-line note pointing to the copy.

STATUS is the current snapshot. Architecture/experience contain design beyond shipped code. Historical pages retain their date/scope and link forward. Contracts say separately whether a producer, consumer, transport or schema is implemented.

Update the owner document when behavior changes; keep this index and the compact context short. Add a dated decision note only when a tradeoff needs history, then link it from the owner document. Avoid a second competing “master plan”.
