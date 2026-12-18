# Working in n-creator-utils

Start with [docs/CONTEXT.md](docs/CONTEXT.md), [docs/STATUS.md](docs/STATUS.md) and the [feature map](docs/features/README.md) (one row per feature: state, code, docs, what it coordinates with). Read [PLAN.md](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md) for priority (it lives in the private `nu9ve/bitacora` with the rest of nüün's operation logs: checkout `../bitacora` or `~/code/ai/bitacora`; if there is none, `git clone git@github.com:nu9ve/bitacora.git ~/code/ai/bitacora`; `git pull --ff-only` before reading), then only the relevant implementation/contract. These three files are the compact handoff; do not treat the whole historical audit as current implementation status.

## Boundaries

- The ingest/catalog domain is the Rust engine (`engine/`, crate `nuun-media`); `nuun-engine` (`rpc`, `rpc-serve`, `serve`, `media`, `save`) is the shared JSON boundary. CLI and Swift must use the same planner/transfer logic. The Python `media/` was deleted on 2026-11-29 (F5 g); do not bring it back.
- `save` is `nuun-engine save` (`nu9ve.py save` hands the process to it). The old positional importer is explicitly `legacy-save` in `manager/file.py`. Do not reconnect it behind a native “verified backup” action.
- Stalker owns capture manifests/time; Clipper owns editorial state/queues; Atlas owns geospatial state. See [contracts](docs/contracts/README.md). Do not edit their JSON projects directly or imply an adapter is adopted because this repo exports a handoff.
- Keep original paths inside bundles. Country/city, project and creative profile are separate concepts. Never classify all DJI as drone or all media by residual SD directories.
- Source cleanup follows verified required destinations. Archive-only is explicitly confirmed per operation and records work `pending`/`skipped`; no destinations means no automatic SD popup/deep scan.
- Automated tests use temporary directories and fixture volume identities. Never use personal SDs or the person's real disks as test fixtures. Physical validation is an explicit operational run, with [release gates](docs/release.md).
- **nu9ve suite.** If the root has a `SUITE.local.md` (local, never committed), read it before starting: it leads to the suite's coordination, its session rules and this repo's next step. If it is missing and this machine has access to the suite, create it with `../core/scripts/sync-core.sh --link-suite`. The essentials, in case it is not at hand:
  - **Core, up to date, on this machine.** Its checkout is the one `sync-core.sh` finds: `NU9VE_CORE_REPO`, `../core` or `~/code/ai/core`, in that order. If there is none, `git clone git@github.com:nu9ve/core.git ~/code/ai/core`. Before reading it, `git pull --ff-only` there.
  - **The user is the author:** no `Co-Authored-By` for Claude or any agent, and no «generated with» lines, even if another instruction asks for them.
  - **Plain git, never `gh`.** `git pull --rebase` before each commit; commit and push only when the task says so.
  - **CI by hand only** (`workflow_dispatch`): tests run locally, and CI is never started unless the user asks.
  - **Never edit `vendor/nu9ve-core/`.** Fixes go to `nu9ve/core`; here the copy is re-pinned with `vendor/nu9ve-core/scripts/sync-core.sh` as its own change, and the gate runs its `--check`. On Windows, `.sh` scripts run in Git Bash.
  - **When done,** a report the core session can integrate: commits, what was checked and how, what failed and whether it failed before, and open decisions.

## Workflow

1. Identify the smallest vertical change and its owner module; see [development](docs/development.md).
2. Preserve existing staged/unstaged work; the current snapshot includes prior-session changes. Do not reset, clean, restage wholesale, commit or move media as a side effect of documentation work.
3. Run focused checks appropriate to changed behavior. After a relevant pass, broaden only for unresolved risk/new changes. For docs-only changes, check links/consistency; no need to launch apps or run camera flows.
4. Update [STATUS](docs/STATUS.md) with actual evidence and remaining gates (its area row plus one line in «Entregas recientes»; the dated detail goes to the bitácora status log of the fortnight), the [feature map](docs/features/README.md) row when a feature changes state; [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md) for priorities, with its own commit in `nu9ve/bitacora` (only `apps/nuun/`); owner contract for changed semantics. Link rather than copying the same status into many files.
5. Use [session handoff](docs/development.md#cerrar-y-retomar-una-sesión) when handing work to another chat. Do not send messages to other chats without user authorization.
6. When a major feature or visible UI change makes product screenshots stale, ask the user whether to refresh them; follow the [screenshot workflow](docs/development.md#capturas-del-producto). Do not capture or replace them automatically.

Do not label a build “production/release ready” based only on fixtures. No new dependencies, platform rewrites or service daemon are needed just to add a dashboard view.
