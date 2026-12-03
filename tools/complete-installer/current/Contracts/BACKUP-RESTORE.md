# Stack backup and restore contract

**Status: 2.21 Phase 2. Backup only. Restore is not implemented.**

## Purpose

`Lifecycle/Backup-KIStack.ps1` takes a minimal, cold, stack-wide directory backup of local operator
configuration and persistent user data of one KI-Stack installation, so that this data can be
recovered after a reinstall or a disk failure. It is not an enterprise backup system: no backup
server, scheduler, VSS, cloud target, incremental backup, deduplication, encryption or backup
database.

## Stack backup is not rollback

| | Rollback (`Contracts/ROLLBACK.md`) | Stack backup (this contract) |
|---|---|---|
| Trigger | automatic, inside an installer transaction | explicit operator action |
| Scope | files changed by that transaction or component | known configuration (B) and user data (D) |
| Location | `backups\complete-installer\<transaction>` and component-specific backups | `backups\stack\kistack-backup-<UTC>` |
| Lifetime | bound to the transaction | independent of any transaction |

The existing mechanisms (transaction rollback backups, `Backup-KIStackOpenWebUIDatabase.ps1`,
component rollback backups, the Integration archive, RAG rollback, model form backups) are
unchanged and are not part of this contract. The stack backup neither reads nor rotates them.

## Data classes

| Class | Meaning | Backed up |
|---|---|---|
| A, rebuildable | installer and module code, Python venvs, models, ComfyUI code, Codex/uv runtimes, component rollback backups | no |
| B, local configuration | explicitly known operator configuration files | yes, if present |
| C, runtime state | PID files, caches, logs, reports, staging, transaction state | no |
| D, persistent user data | OpenWebUI data, RAG sources and state, ComfyUI user data | yes, if present |
| E, secrets | DPAPI credential stores, API keys, tokens, `%LOCALAPPDATA%\KI-Stack\secrets\...`, `.webui_secret_key`, SearXNG `secret_key` | no |

## What is backed up

Only these paths, relative to `TargetRoot`. Nothing is collected by wildcard (no recursive
`*.json`/`*.yaml`). A missing path is skipped and is not an error (`required: false`).

| id | Class | Source | Type |
|---|---|---|---|
| `rag-sources-config` | B | `modules\rag\Config\sources.json` | file |
| `comfyui-extra-model-paths` | B | `modules\comfyui\extra_model_paths.yaml` | file |
| `desktop-control-config` | B | `tools\desktop-control\current\Config\desktop-control.config.json` | file |
| `desktop-control-policy` | B | `tools\desktop-control\current\Config\desktop-control.policy.json` | file |
| `openwebui-data` | D | `OpenWebUI\data` (OpenWebUI `DATA_DIR`), without `cache\` | directory |
| `rag-sources` | D | `data\rag\sources` | directory |
| `rag-state` | D | `state\rag\state.json` | file |
| `comfyui-user` | D | `data\comfyui\user` | directory |
| `comfyui-output` | D | `data\comfyui\output`, only with `-IncludeComfyUIOutput` (default off) | directory |

## What is not backed up

Everything else, in particular: class A, C and E; `modules\rag\Config\rag.config.json` (overwritten
by every RAG install, so rebuildable); generated starters (they can contain configured keys);
`OpenWebUI\data\cache\`; ComfyUI output by default; `state\rag\rollback-archive.json`; all other
backup classes under `backups\`; WSL distributions.

## Secret boundary

The manifest always records `"containsSecrets": false`. No KI-Stack secret store (class E) is read.
Files named `.webui_secret_key` are skipped wherever they occur inside a backed-up directory.
There is no secret migration and no password archive.

`containsSecrets: false` refers to KI-Stack-managed secret stores. `webui.db` itself is user data
and can contain records OpenWebUI stores for its own users (for example password hashes or
connection settings entered in the OpenWebUI UI). Treat every stack backup as sensitive.

**Open limitation, OpenWebUI secret key.** The KI-Stack starter sets `WEBUI_SECRET_KEY` from
`state\openwebui\.webui_secret_key`. This repository's code shows that key is used for OpenWebUI
sessions/JWTs. Whether OpenWebUI 0.11.x also uses it to encrypt database content that would be
unreadable after a restore without the same key is not settled. The key is deliberately not backed
up. A future restore must address this before it is declared complete.

## Cold backup requirement

The backup is cold. OpenWebUI must be stopped. Before anything is written, the script looks for an
OpenWebUI process of this `TargetRoot` (same command-line pattern as `Stop-KIStack-Applications.ps1`
and `Restore-KIStackOpenWebUIDatabase.ps1`: venv path `python\venvs\openwebui` plus `open_webui`).
If one runs, the script fails closed, writes nothing, and asks the operator to stop the stack
(`Stop-KIStack.cmd`) or OpenWebUI first. It never stops or starts anything itself. The operator
must not start OpenWebUI while the backup runs.

OpenWebUI consistency: with OpenWebUI stopped there is no writer, so `webui.db` together with any
`-wal`/`-shm` sidecar, `uploads\` and `vector_db\` are copied as one consistent set. This is the
"stop, copy" strategy the OpenWebUI database contract already classifies as consistent. The online
`VACUUM INTO` mechanism of `Backup-KIStackOpenWebUIDatabase.ps1` is not reused here, because it only
covers `webui.db` (a DB-only snapshot would not match uploads and vector store), and it is not
deployed to `TargetRoot` (it ships only inside the Agent Pack payload). No second SQLite
implementation exists in the stack backup.

## Backup structure

```
<TargetRoot>\backups\stack\
  kistack-backup-<yyyyMMddTHHmmssZ>\
    manifest.json
    SHA256SUMS.txt
    data\<sourceRelativePath>...
```

Under `data\` each item keeps its path relative to `TargetRoot`. Work happens in
`backups\stack\.kistack-backup-<UTC>.partial` and is renamed to the final name only after
`manifest.json` and `SHA256SUMS.txt` are complete.

## Manifest schema (`schemaVersion` 1.0)

```json
{
  "schemaVersion": "1.0",
  "createdAtUtc": "2026-12-03T18:45:00.0000000Z",
  "targetRoot": "<absolute TargetRoot>",
  "machineName": "...",
  "kiStackVersion": "2.20.0",
  "openWebUIVersion": "0.11.4",
  "containsSecrets": false,
  "backupType": "cold-directory",
  "options": { "includeComfyUIOutput": false },
  "components": { "<id>": { "recorded": "...", "installed": "..." } },
  "items": [
    {
      "id": "openwebui-data",
      "dataClass": "D",
      "sourceRelativePath": "OpenWebUI\\data",
      "backupRelativePath": "data\\OpenWebUI\\data",
      "type": "directory",
      "required": false,
      "fileCount": 0,
      "sizeBytes": 0,
      "excludedRelativePaths": ["cache"]
    }
  ]
}
```

`kiStackVersion` and `components` come from `Get-KIStackStatus.ps1 -AsJson` (`versions`), so the same
local sources as the status contract are used; `BUILD-REPORT.json` is never read.
`openWebUIVersion` comes from exactly one `open_webui-<version>.dist-info` in the OpenWebUI venv.
Values that cannot be determined are `null`; they never block the backup. `items` lists exactly the
items that were present and backed up.

## SHA256 contract

`SHA256SUMS.txt` lists every file in the backup except itself, including `manifest.json`. One line
per file: `<lowercase sha256>  <path relative to the backup root>` (two spaces, `\` separators),
sorted ordinally by path, UTF-8 without BOM, CRLF. Directories are not hashed.

## Fail-closed behaviour

- OpenWebUI running: abort before anything is written.
- Any copy, manifest or hash error: the `.partial` directory of this run is removed and the script
  throws; no final backup directory is created.
- A junction or symlink inside a source path, or a source of unexpected type: abort; links are never
  followed, so nothing outside `TargetRoot` is read.
- Name collision with an existing backup of the same second: abort.
- Only this run's own `.partial` directory is ever cleaned up. A leftover `.partial` from a killed
  process is not a valid backup and is left for the operator.

## Result object

`passed`, `backupPath`, `createdAtUtc`, `itemsIncluded`, `filesHashed`, `sizeBytes`,
`containsSecrets`, `retention { requested, deleted }`. No file list on stdout.

## Retention

`-RetentionCount` defaults to `0`: nothing is deleted. With `N > 0`, only completed stack backups
(`backups\stack\kistack-backup-<UTC>` with `manifest.json` and `SHA256SUMS.txt`) beyond the `N`
newest by name are deleted. No other backup class is touched.

## Invocation

```
pwsh -NoProfile -File <TargetRoot>\installer\complete\Lifecycle\Backup-KIStack.ps1 [-TargetRoot <path>] [-IncludeComfyUIOutput] [-RetentionCount <n>]
```

Run from the installed copy, `TargetRoot` defaults to the installation root. There is no central
root starter yet; adding one changes the central starter contract and is out of scope for Phase 2.

## Restore

Not implemented in Phase 2.

## Known limitations

- Process detection relies on `Win32_Process.CommandLine`; an OpenWebUI started under another user
  account without access to its command line is not detected.
- No integrity check of `webui.db` contents (no SQLite logic in the stack backup).
- Full directory copy every time; no compression, encryption or off-host copy.
- The OpenWebUI secret key boundary above is unresolved.
