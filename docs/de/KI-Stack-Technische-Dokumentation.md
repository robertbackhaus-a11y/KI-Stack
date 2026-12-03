# KI-Stack 2.20.0 – Technische Dokumentation

KI-Stack ist ein transaktionsgesicherter lokaler Windows-KI-Stack. Complete Installer `2.20.0` ist das aktuell veröffentlichte GitHub-Release.

Der Validierungsstand muss nach Umfang getrennt betrachtet werden: Die letzte vollständige physische Greenfield-Installation auf einem leeren Windows-Zielsystem wurde mit 2.4.0 durchgeführt und verifiziert; Complete Installer 2.10.0 bleibt der dokumentierte Referenzlauf für Gesamt-Regression plus reales Zielsystem. Spätere Releases ergänzten weitere reale Zielsystem-, Komponenten-, Upgrade-/Reconcile-, Security- und Paketvalidierungen, ohne damit einen neueren vollständigen Windows-Greenfield-Lauf auf einem leeren Zielsystem zu behaupten.

Die aktuelle 2.18-Architektur umfasst den mit 2.15 eingeführten MCP Runtime als primären Terminal-/Host-Control-Pfad für MCP-fähige Profile, autonomes Local Control auf genau dieser Runtime seit 2.16 sowie natives persistentes OpenWebUI-Memory einschließlich Datenbank-Backup-/Restore-Schutz seit 2.17. Open Terminal bleibt installiert und als ausdrücklicher Fallback-/Rollback-Pfad unterstützt. 2.18 ergänzt darauf die zentral verwaltete Windows-UI-Automation-Basis WinApp `0.6.1` und die kontrollierte semantische UIA-Schicht Desktop Control (jetzt `0.1.1`). 2.19 stellt Desktop Control als zehn `ui_*`-Tools auf demselben MCP Runtime bereit; 2.20 ergänzt den deterministischen Runner `ui_execute_workflow`, die Trennung von Status und Health im MCP Runtime sowie die providerunabhängige Modellwahl -- ohne zweite Agentenarchitektur, Policy-Schicht oder Runtime.

## Aktive Komponenten

| Komponente | Version |
|---|---:|
| Foundation / Runtime | 1.0.9 |
| Python / Git | 1.1.5 |
| ComfyUI | 1.2.4 |
| Models / Workflows | 2.0.3 |
| Applications | 1.4.12 |
| Integration | 1.5.12 |
| Cutover Runtime | 1.6.16 |
| Codex Local | 0.2.1 |
| RAG | 0.4.0 |
| MCP Runtime | 0.3.0 |
| Open Terminal | 0.1.1 |
| WinApp | 0.6.1 |
| Desktop Control | 0.1.1 |
| Production Recovery | 1.7.0-r7 |
| Validation Gate | 1.0.3 |
| Target Acceptance | 1.0.10 |
| OpenWebUI Visual Pack | 2.0.5 |
| OpenWebUI Agent Pack | 1.10.0 |
| Complete Installer | 2.20.0 |

Referenz- und Mindestversion von ComfyUI für reproduzierbare Neuinstallationen und Reconcile ist `v0.34.0`; eine bestehende, unterstützte neuere Installation bleibt erhalten und wird nie automatisch zurückgestuft. `ReferenceVersion` von Open WebUI ist `0.11.4`, `MinimumSupportedVersion` bleibt `0.11.3` -- jede installierte Version ab `0.11.3` wird unterstützt, und eine bestehende, unterstützte neuere Installation bleibt ebenso erhalten, nie automatisch auf exakt die Referenz zurückgestuft.

OpenWebUI Agent Pack `1.10.0` verwaltet `ki-stack-it-technik`, `ki-stack-allgemein` und `ki-stack-research`. MCP-fähige Produktionsprofile verwenden den MCP Runtime dort, wo Terminal-/Host-Control erlaubt ist. `ki-stack-research` besitzt bewusst keine MCP-Terminalbindung und kombiniert dynamisch gebundenes lokales RAG-Knowledge, SearXNG-Websuche und den isolierten Pyodide-Code-Interpreter. Natives OpenWebUI-Memory ist für `ki-stack-it-technik` und `ki-stack-allgemein` aktiviert und für `ki-stack-research` deaktiviert; der Ballistics Pack hält Memory für `ki-stack-18bravo` deaktiviert. Reconcile erhält zulässige live/UI-gepflegte Metadaten sowie KI-Stack-MCP-Bindungen, statt sie stillschweigend zu entfernen. RAG `0.4.0` stellt globale und isolierte projektbezogene Knowledge-Collections bereit.

Heretic ist das vom Installer bereitgestellte Standard-Chat-LLM, keine Pflicht. Nomic dient ausschließlich Embeddings. Z-Image verwendet nur `Qwen3-4b-Z-Image-Engineer-V4-Q8_0.gguf`. Die visuelle Ausführung ist auf Z-Image Turbo und WAN2.2 T2V 14B mit beiden High-/Low-LightX2V-4-Step-LoRAs begrenzt.

### Modellwahl (providerunabhängig)

- Der Stack ist modellagnostisch: Der Betreiber wählt Provider und Chatmodell. Weder Heretic noch ein anderes bestimmtes Modell (z. B. ein Qwen3.8-27B) ist Pflicht, und kein Codepfad verzweigt nach Modellfamilie.
- Provider-Vertrag: eine OpenAI-kompatible Chat-API. Standard-Provider ist LM Studio unter `http://127.0.0.1:1234/v1`; jeder lokale Provider ist austauschbar, solange er denselben API-Vertrag bedient und OpenWebUI seine Modelle anbietet.
- Modellauswahl-Vertrag (Agent Pack): Laufzeitparameter `-BaseModelId`, sonst `baseModelId` in `Config/agent-pack.config.json` (Standard `null`), sonst das einzige angebotene verwendbare Modell, sonst `defaultBaseModelId` (Installer-Default), falls angeboten. Jede syntaktisch gültige angebotene ID wird akzeptiert; Arena-, Embedding- und Workspace-Profilmodelle werden nie verwendet. Ohne eindeutiges Ergebnis bricht der Lauf mit der Liste der angebotenen IDs ab. Alle drei Agent-Profile erben das gewählte Modell.
- Natives Tool Calling (`function_calling = native`) ist für MCP Runtime, Desktop Control, Visual Pack und die Research-Werkzeuge erforderlich; ein Modell ohne Tool Calling kann chatten, diese Funktionen aber nicht nutzen.
- Ein Modellwechsel erfordert keinen Rebuild von MCP Runtime oder Desktop Control: MCP Runtime enthält keine Modell-ID. Nur das Agent Pack wird mit dem neuen Basismodell erneut ausgeführt (vorher das neue Modell an der LM-Studio-Verbindung in OpenWebUI zulassen, weil das Paket diese Verbindung auf das gewählte Modell begrenzt).
- Modulspezifische Modelleinstellungen bleiben modulgebunden und konfigurierbar, z. B. `chatModel` von Codex Local in `codex-local.config.json`.


## Modellbeschaffung

Das zentrale versionierte Manifest enthält revisionsgebundene Quellen, Dateinamen, Größen und SHA-256-Werte. Zuerst wird ein gültiges installiertes Ziel wiederverwendet, danach ein optionaler geprüfter Cache/Preload. Fehlende Dateien werden automatisch in den Transaktionszustand geladen und, sofern unterstützt, per Range fortgesetzt. Die atomare Aktivierung erfolgt erst nach vollständiger Größen- und SHA-256-Prüfung. Netzwerkausfälle bleiben fortsetzbar; falsche Größe oder falscher Hash schlägt fehl.

Git und Complete-Installer-ZIP enthalten keine Modellgewichte. Preloads sind optional und keine Installationsvoraussetzung.


## SearXNG, nginx und Valkey

SearXNGs lokaler Suchendpunkt läuft unter `uwsgi` hinter einem `nginx`-Reverse-Proxy unter `/searxng`, gestützt durch `valkey-server` als lokalen Cache-/Ratenlimiter-Speicher. Für diesen Dienst existieren zwei unabhängige Installationspfade:

- Die Cutover-Runtime-Komponente kann einen eigenen, dedizierten `ki-stack-searxng.service`-systemd-Unit installieren.
- Die Integration-Komponente kann den generischen `uwsgi.service`-Unit installieren (der eigene `apps-enabled`-Mechanismus des Debian-Pakets).

Beide gelten als gleichwertig gültiges Signal einer bereits laufenden SearXNG-Instanz. Bevor einer der beiden Pfade eine Neuinstallation durchführt, prüft er direkt gegen das lokale Backend; antwortet dort bereits eine gesunde Instanz, wird diese übernommen und keine zweite, portkonfliktäre Installation gestartet.


## LM Studio und Codex Local

LM Studio wird über `winget` installiert; sein lokaler API-Server wird dabei nicht mitgestartet. Der verwaltete Starter `Start-KIStack-LMStudio.cmd` (erzeugt unter `C:\KI-Stack\modules\applications`) löst LM Studios `lms`-CLI auf — entweder bereits im `PATH`/unter `%USERPROFILE%\.lmstudio\bin`, oder, bei einem allerersten Lauf, indem er einmalig die GUI startet und begrenzt darauf wartet, dass `lms` dort nach LM Studios eigener Ersteinrichtung erscheint — und startet anschließend den lokalen API-Server, wobei er vor der Rückkehr bestätigt, dass dieser unter `http://127.0.0.1:1234/v1/models` antwortet.

Codex Local benötigt genau diesen Endpunkt. Der Complete Installer ruft den LM-Studio-Starter unmittelbar vor der Konfiguration des Codex-Local-Profils auf, damit der Endpunkt rechtzeitig bereitsteht; ist er nach dem begrenzten Warten weiterhin nicht erreichbar, schlägt der Schritt mit einer klaren Fehlermeldung fehl, statt stillschweigend fortzufahren.


## MCP Runtime und Local Control

MCP Runtime (eingeführt mit KI-Stack 2.15, jetzt `0.3.0`) ist eine eigenständige Complete-Installer-Komponente und der primäre Terminal-/Host-Control-Backendpfad für MCP-fähige OpenWebUI-Profile. Er läuft lokal auf `127.0.0.1:8021` über OpenWebUIs standardisierten MCP-Tool-Server-Mechanismus und stellt zwölf validierte Werkzeuge für Command-Ausführung, Prozesssteuerung, Filesystem-Operationen, Suche und Dateianzeige bereit.

KI-Stack 2.16 ergänzt Local Control auf genau dieser vorhandenen Runtime. Bewusst entstehen kein zweiter Windows-Control-Dienst, kein zusätzlicher Port und kein zusätzliches Credential. Windows-, WSL-, Prozess-, Filesystem-, Service-, Registry-, Task- und Anwendungssteuerung verwendet die vorhandene MCP-Oberfläche, insbesondere `run_command`, PowerShell und die bestehenden KI-Stack-Lifecycle-Skripte.

KI-Stack 2.18 integriert MCP Runtime zusätzlich vollständig in den zentralen Start-/Stop-Lifecycle: Der zentrale Stack-Start startet MCP Runtime über dessen eigenen Starter und prüft ihn über den vorhandenen MCP-Health-Vertrag, bevor OpenWebUI startet; schlägt Start oder Health fehl, startet OpenWebUI nicht. Der zentrale Stop stoppt OpenWebUI zuerst, MCP Runtime zuletzt -- über denselben vorhandenen Stopper, idempotent bei bereits gestopptem Zustand. MCP Runtime erscheint dadurch weiterhin im zentralen Health-/Status-Bericht (Prozessidentität plus Endpoint-Erreichbarkeit).

KI-Stack 2.20 behält diese eine Runtime bei und ändert nur Lifecycle und Tool-Oberfläche: `Status` prüft PID, Prozessidentität und Listener ohne MCP-Handshake; `Health` führt einen echten MCP-`initialize` plus `list_tools` aus und vergleicht die erwartete Tool-Oberfläche; `Start` startet den Prozess, wartet auf den Listener und führt genau einen Healthcheck aus (kein wiederholtes Full-Health-Polling); `Stop` stoppt nur den exakt über PID plus Identität verifizierten Prozess und benötigt keinen Healthcheck. Lifecycle-Ergebnisse enthalten `listenerReadyMs`, `healthCheckMs`, `startupDurationMs` und `durationMs`. Das neue MCP-Tool `ui_execute_workflow` führt mehrere bestehende `ui_*`-Operationen sequenziell in einem Aufruf aus: höchstens ein Retry je Schritt, kein Backoff, Abbruch beim ersten Fehler; ein im Workflow aufgelöster Fensterkontext wird für spätere Schritte wiederverwendet (explizite Request-Werte haben immer Vorrang, kein persistenter Cache, keine gecachten UIA-Elementobjekte) und bei Ungültigkeit einmalig innerhalb desselben Retry-Limits neu aufgelöst. Ergebnisse enthalten `durationMs`, `desktopControlCalls`, `desktopControlDurationMs`, `retries`, `contextHits`, `contextRefreshes` und die Dispatcher-Dauer je Schritt. Es gibt keine persistente Monitoring-Infrastruktur.


## Desktop Control und WinApp

WinApp `0.6.1` ist die zentral verwaltete Windows-UI-Automation-Basis. Desktop Control `0.1.1` kapselt diese Basis als kontrollierte semantische UIA-Schicht darauf.

Jede Desktop-Control-Anfrage folgt dem festen Ablauf Resolve -> Validate -> Act -> Re-observe -> Verify. Vor jeder Aktion wird das Ziel eindeutig aufgelöst (genau ein Fenster, genau ein Element); Policy-, Interactability- und Secret-Context-Prüfungen greifen davor. Mutierende Operationen gelten nur dann als erfolgreich, wenn eine unabhängige Postcondition bestätigt ist -- ein CLI-Exitcode allein genügt nicht.

Nicht freigegeben sind rohe Keyboard-/Mouse-Injection, beliebige oder ungekapselte WinApp-Ausführung sowie nicht verifizierte Backend-Fähigkeiten.

Der Complete Installer integriert WinApp und Desktop Control in Reconciliation und Payload-Parity. Es entsteht kein neuer Dienst, kein neuer Port, kein neues Credential und keine neue Windows-Control-Service-Instanz. Die MCP-Anbindung von Desktop Control wurde mit 2.19 über die `ui_*`-Tools des MCP Runtime aktiviert; Desktop Control selbst ist in 2.20 unverändert.

## Native Memory

KI-Stack 2.17 verwendet OpenWebUIs eigenes lokales natives Memory und führt weder einen KI-Stack-spezifischen Memory-Service noch ein separates Vector-/Datenbank-Backend ein.

Profilpolitik:

- Memory aktiviert: `ki-stack-it-technik`, `ki-stack-allgemein`
- Memory deaktiviert: `ki-stack-18bravo`, `ki-stack-research`
- `roleplay`: außerhalb der verwalteten Memory-Policy

Memory liegt in OpenWebUIs `webui.db`, ist benutzerbezogen und kann für denselben authentifizierten Benutzer chat- und profilübergreifend wiederverwendet werden. Die Chat-/Request-Aktivierung hängt weiterhin von `features.memory=true` ab; OpenWebUI 0.11.3 bietet keinen persistenten serverseitigen Standard für dieses Request-Flag.

2.17 ergänzt außerdem ein Online-SQLite-Datenbankbackup über `VACUUM INTO`, verpflichtende Integritätsprüfung sowie kontrolliertes Restore mit Sicherheitsbackup vor dem Restore, WAL-/SHM-Behandlung und anschließender Health-Verifikation. Ein reales Online-Backup der Produktionsdatenbank wurde durchgeführt. Die Restore-Acceptance erfolgte gegen eine kontrollierte temporäre Datenbankkopie; ein Restore der Produktionsdatenbank wurde nicht durchgeführt.


## Open Terminal

Open Terminal `0.1.1` bleibt eine eigenständige, vollständig unterstützte Complete-Installer-Komponente. Seit 2.15 ist es jedoch nicht mehr die Standardintegration für Terminal-/Host-Control produktiver MCP-fähiger Profile; der MCP Runtime ist der primäre Pfad.

Open Terminal bleibt als ausdrücklicher Fallback- und Rollback-Pfad unter `http://127.0.0.1:8000` verfügbar. Es verwendet die verwaltete Python-/uv-Runtime, einen eigenen persistenten DPAPI-geschützten API-Key, begrenzte Readiness-Prüfungen, Prozessidentitätsprüfung sowie den zentralen KI-Stack-Start-/Stop-/Status-Lifecycle.

Wird dieser Fallback über OpenWebUIs Legacy-OpenAPI-Tool-Server-Pfad verwendet, bleibt dafür eine separate explizite Registrierung erforderlich. Der normale MCP-basierte KI-Stack-Betrieb hängt von dieser Registrierung nicht ab.

## Transaktionen und OpenWebUI

Installation und Upgrade verwenden Komponentenplanung, begrenzte Backups, protokollierten Zustand, realen Versions-Readback, Resume, Recovery und Rollback. Eine Komponente wird erst nach erfolgreichem Deployment und Readback als abgeschlossen gespeichert. Rollback betrifft ausschließlich die aktive Transaktion. Eine erstmalige WSL2-Aktivierung kann einen Windows-Neustart erfordern; der Installer bricht dann mit Exitcode `31` ab, was fortsetzbar ist und keinen Rollback auslöst.

Für die OpenWebUI-Visual-/Agent-Verwaltung kann ein temporärer Administrator-API-Key verdeckt als `SecureString` abgefragt werden. Er wird nur im Arbeitsspeicher verwendet, nicht in Berichte, State, Kommandozeilen oder Umgebungsdateien geschrieben und soll anschließend widerrufen werden. Ohne diesen Key bleiben der Rollback des temporären Knowledge-Bootstrap-Experiments und die Konfiguration der Code-Interpreter-Verbindung manuelle Nacharbeit (`CredentialRequiredForApiReadback` / `CredentialRequiredForApiConfiguration`).

MP4 bleibt genau ein persistenter Dateianhang über das native `files`-Event und `/api/v1/files/{id}/content`.


## Validierungsumfang

Die Validierungsnachweise werden bewusst danach getrennt, was tatsächlich ausgeführt wurde:

- **2.4.0**: letzte vollständige physische Greenfield-Installation auf einem leeren Windows-Zielsystem einschließlich WSL2-/Debian-Foundation, ComfyUI, LM Studio mit verwaltetem lokalem Serverstart, SearXNG, Codex Local und RAG.
- **2.10.0**: dokumentierter Gesamt-Regressionstest plus realer Zielsystemlauf auf einem bestehenden System. Die Complete-Installer-/Cutover-Runtime-Transaktion wurde erfolgreich abgeschlossen, unterstützte ComfyUI- und OpenWebUI-Installationen blieben erhalten und LM Studio war nach der Transaktion weiterhin erreichbar. Siehe `docs/releases/complete-installer-v2.10.0.md`.
- **2.13.0**: deterministische Source-/Paketvalidierung plus zusätzliche reale Zielsystemnachweise: OpenWebUI-Credential-Bootstrap, Codex Local `0.2.1` mit isoliertem `CODEX_HOME` und realem Login -> Starter -> `codex exec` sowie ein realer SearXNG-gestützter Websuche-Tool-Calling-Nachweis für `ki-stack-research`.
- **2.14.0**: realer Complete-Installer-Lauf gegen ein bestehendes Zielsystem mit tatsächlich installiertem Open Terminal, sichtbarem Heartbeat im erhöhten Lauf und anschließendem `SkippedAlreadyCompliant`; deterministischer Build und PackageSelfTest wurden ebenfalls bestätigt.
- **2.15.0**: MCP Foundation real auf dem Zielsystem validiert, einschließlich MCP-Bindungen der produktiven Profile, realer MCP-Tool-Aufrufe, Rollback-/Fallback-Verhalten, Credential-Synchronisierung und korrigierter Cutover-Runtime-Compliance-Erkennung.
- **2.16.0**: reale Local-Control-Validierung auf Basis des vorhandenen MCP Runtime, einschließlich Filesystem-, Prozess-, Working-Directory-, Windows-Abfrage-, Anwendungssteuerungs- und Ballistics-MCP-Binding-Preservation-Verhalten.
- **2.17.0**: reale Native-Memory-Add/Search/Delete-Acceptance, Agent-Pack-Memory-/Profil-Policy-Validierung, reales Online-Backup von `webui.db` bei weiter gesundem OpenWebUI sowie kontrollierte Restore-Acceptance gegen eine temporäre Datenbankkopie. Repository-Regression: 34/34 PASS.
- **2.18.0**: reale Desktop-Control-Ende-zu-Ende-Validierung für `list_windows`, `inspect_window`, `find_element`, `get_properties`, `get_value`, `wait_for`, `set_value` (inklusive unabhängigem Readback), `invoke` (inklusive erneuter Tree-Beobachtung) und `focus` (inklusive Focus-Readback) sowie Reconcile-, Repair-, Idempotenz- und Payload-Parity-Nachweise. Kein breiter MCP-Integrationsclaim.
- **2.18.1**: Hotfix. Der zentrale Desktop-Control-Reconcile-Schritt des Complete Installers lief bislang im selben, langlebigen Orchestrator-Prozess wie jede andere Komponente; auf dem realen Zielsystem scheiterte dabei die unmittelbar auf Install folgende Validate-Phase, obwohl beide Aktionen einzeln, jeweils in einem frischen Prozess, real erfolgreich waren. Install/Upgrade/Repair und die anschließende Validate laufen jetzt jeweils in einem frischen `pwsh`-Prozess; Desktop Control erhält zusätzlich einen optionalen, transaktionsgebundenen Backup-Root, und ein bereits vollständig zurückgerollter Failed-Step blockiert einen späteren Lauf nicht mehr über seinen eigenen, dann irrelevanten Backup-Pfad. Live gegen das reale betroffene Zielsystem verifiziert (echtes `winapp.exe`); kein neuer Funktionsumfang, keine neue Greenfield-Behauptung. Behebt außerdem einen real reproduzierten Defekt, bei dem OpenWebUIs eigener `Path.cwd()`-Fallback für `WEBUI_SECRET_KEY` das jeweils aktuelle Arbeitsverzeichnis der äußersten Starter-Kette übernahm (z. B. `C:\Windows\System32` bei einer wie üblich geöffneten erhöhten Shell) und dort ohne Admin-Rechte am Persistieren des Schlüssels scheiterte; der generierte OpenWebUI-Starter setzt `WEBUI_SECRET_KEY` jetzt selbst aus einem einmalig erzeugten, kryptografisch zufälligen, persistenten Schlüssel unter `<TargetRoot>\state\openwebui\.webui_secret_key` und migriert einen bereits bestehenden, legitimen Schlüssel unter `<TargetRoot>\.webui_secret_key`, damit bestehende Sessions nicht ungültig werden. Applications steigt von 1.4.11 auf 1.4.12, damit ein bestehendes Zielsystem diesen Fix im generierten Starter-Inhalt über einen regulären Upgrade-/Repair-Lauf tatsächlich erhält, statt bei unveränderter Komponentenversion als Skip geplant zu werden.
- **2.18.2**: Hotfix. Der zentrale, auf jedem Zielsystem deployte `Start-KIStack.cmd`/`Stop-KIStack.cmd` rief bislang direkt den alten Cutover-Kern (`modules\cutover\*-KIStack.cmd`) auf und erreichte damit nie `-Mode Start`/`-Mode Stop` (`Invoke-KICompleteLifecycle`) -- MCP Runtime und Open Terminal wurden beim zentralen Start/Stop dadurch nie gestartet bzw. gestoppt, und das MCP-Health-Gate vor Open WebUI griff nicht. Die deployten Lifecycle-Vorlagen rufen jetzt `installer\complete\Invoke-KIStackCompleteInstaller.ps1 -Mode Start`/`-Mode Stop` auf, die intern weiterhin denselben Cutover-Kern nutzen, jetzt aber korrekt um MCP Runtime und Open Terminal ergänzt; die bestehende Stop-Bereinigung verwaister Prozesse/WSL/Registry-Einträge bleibt unverändert erhalten. Behebt außerdem einen real reproduzierten Open-Terminal-Defekt, bei dem die getrackte PID die des `uv`/`uvx`-Launcher-Prozesses statt des echten, langlebigen Listener-Prozesses sein konnte, an den übergeben wird (der Launcher beendet sich selbst, oft mit Exitcode 0, sobald das Tool übernimmt); Status/Stop verifizieren jetzt die Prozessidentität (Name, `CommandLine`, Port) gegen einen `Get-NetTCPConnection`-gestützten Fallback auf den echten Listener, sobald die getrackte PID fehlt, veraltet oder nicht identitätsgeprüft passt; der bestehende PID-Wiederverwendungsschutz bleibt erhalten. Ein verwandter Defekt in `Wait-KIOpenTerminalHealthy`, der den sauberen Exitcode-0-Handoff des Launchers fälschlich wie einen Absturz behandelte, ist ebenfalls behoben. Behebt außerdem eine real reproduzierte ComfyUI-Stop-Race-Bedingung: das generierte Stop-Skript prüft jetzt unmittelbar vor jedem `Stop-Process`-Aufruf erneut, ob der Prozess noch existiert, und wertet einen zwischenzeitlich von selbst beendeten Prozess als erfolgreich gestoppt statt als Fehler; ein tatsächlich noch laufender, nicht stoppbarer Prozess wird weiterhin als echter Fehler gemeldet. Open Terminal steigt von 0.1.0 auf 0.1.1 und Cutover Runtime von 1.6.14 auf 1.6.15, damit ein bestehendes Zielsystem diese beiden Fixes über einen regulären Upgrade-/Repair-Lauf tatsächlich erhält, statt bei unveränderten Komponentenversionen als Skip geplant zu werden -- dieselbe Lücke, die für Applications bereits in 2.18.1 geschlossen wurde. Behebt außerdem einen real reproduzierten WSL-Keeper-Defekt, live gegen eine echte Debian-WSL-Instanz verifiziert: der Start des Keepers über eine Login-Shell (`-u root -- bash -lc "exec sleep infinity"`) ließ dessen Windows-seitigen wsl.exe-Launcher innerhalb von rund einer Sekunde sterben, wodurch Debian kurz nach dem gemeldeten Running-Zustand wieder auf Stopped zurückfiel. Der Keeper startet jetzt über `wsl.exe -d Debian --exec /bin/sleep infinity` (keine Shell, keine Login-Session); ob er lebt, entscheidet ausschließlich ein echter `pgrep -f 'sleep infinity'`-Check innerhalb von Debian, sodass eine veraltete oder fehlende Windows-Launcher-PID (nur noch Best-Effort-Zusatzinfo) einen real laufenden Keeper nie mehr als gestoppt meldet; `Get-KIStackStatus.ps1`s WSL-Keeper-Erkennung wurde entsprechend korrigiert. Integration steigt von 1.5.11 auf 1.5.12 und Cutover Runtime weiter von 1.6.15 auf 1.6.16, damit ein bestehendes Zielsystem diesen Fix tatsächlich erhält -- dieselbe Lücke wie oben, da der Fix in generiertem Inhalt liegt, der von der Reconcile-/Plan-Logik nur bei geänderter Komponentenversion neu ausgeliefert wird. Kein neuer Funktionsumfang, keine neue Greenfield-Behauptung.

- **2.19.0**: Desktop Controls UIA-Operationen sind jetzt als zehn flache, konkret typisierte MCP-Tools erreichbar (`ui_list_windows`, `ui_inspect_window`, `ui_find_element`, `ui_get_properties`, `ui_get_value`, `ui_screenshot`, `ui_wait_for`, `ui_set_value`, `ui_invoke`, `ui_focus`), registriert auf derselben FastMCP-Instanz und demselben Port (`server:mcp:ki-stack-mcp-runtime`, `127.0.0.1:8021`), auf dem bereits die Open-Terminal-Tools laufen -- kein neuer MCP-Server, Port oder Credential; `scroll`/`send_input`/roher winapp-Zugriff bleiben strukturell nicht vorhanden, nicht nur policy-geblockt. Jedes Tool ist ein reiner Transport auf Desktop Controls eigenen Dispatcher, ausschließlich aufgelöst unter `<TargetRoot>\tools\desktop-control\current\Invoke-KIStackDesktopControl.ps1`, kein PATH-Fallback; ein von Desktop Control selbst gemeldetes Business-Ergebnis (`SecretContextBlocked`, `PostconditionNotProven`, ...) wird unverändert durchgereicht, nur ein Transportfehler löst einen MCP-Tool-Fehler aus. Damit ist der oben genannte offene Punkt "Desktop-Control-MCP-Anbindung" geschlossen. Behebt außerdem eine real vorhandene, bisher unentdeckte Delivery-Lücke: mcp-runtime materialisierte anders als winapp/desktop-control nie einen persistenten Paketbaum auf dem Zielsystem -- die eigenen Start-/Stop-Skripte verwiesen fest auf einen transaktionsgebundenen Payload-Staging-Ordner, und weder `Test-KIMcpRuntime` noch `Test-KICompleteMcpRuntimeCompliant` verglichen den deployten Inhalt jemals mit der Quelle, sodass ein geänderter Payload bei unveränderter Komponentenversion stillschweigend als `SkippedAlreadyCompliant` gemeldet statt reconciled wurde. mcp-runtime deployt jetzt einen persistenten, source-parity-geprüften Paketbaum unter `<TargetRoot>\tools\mcp-runtime\current\` (nach dem Vorbild von winapp/desktop-control), akzeptiert ein extern vorgegebenes `-BackupRoot` (derselbe 2.18.1-BackupRoot-Fix von Desktop Control, hier übernommen), und der eigene `mcp-runtime`-Schritt des Complete Installer führt Install/Upgrade/Repair+Validate jetzt über einen frischen, isolierten `pwsh`-Prozess aus, analog zu Desktop Controls eigener Härtung. Die Abhängigkeitsreihenfolge in `Contracts/COMPONENTS.json` ist korrigiert auf `python-git -> winapp -> desktop-control -> mcp-runtime` (mcp-runtime `requires` jetzt desktop-control, transitiv winapp), da die eigenen `ui_*`-Tools den Dispatcher-Pfad von Desktop Control bedingungslos auflösen. mcp-runtime steigt von 0.1.0 auf 0.2.0 und Desktop Control von 0.1.0 auf 0.1.1, damit ein bestehendes Zielsystem diese Fixes über einen regulären Upgrade-/Repair-Lauf tatsächlich erhält, statt bei unveränderten Komponentenversionen als Skip geplant zu werden. Behebt außerdem eine real reproduzierte `FastMCPDeprecationWarning`: Die Client-Konstruktion des `OpenAPIProvider` in `mcp_launcher.py` verwendete einen einfachen `httpx.AsyncClient` (als `httpx2` aliasiert), was fastmcp `4.0.3` (die tatsächlich vom gepinnten `open-terminal[mcp]==0.11.34` aufgelöste Version, reproduzierbar verifiziert, nicht nur angenommen) als veraltet meldet zugunsten eines echten `httpx2.AsyncClient` -- `httpx2` ist ein eigenständiges, separates Paket, das bereits transitiv über denselben Pin aufgelöst wird. Keine neue Greenfield-Behauptung.
- **2.20.0**: Konsolidierungsrelease (deterministisches `ui_execute_workflow`, workflow-lokale Wiederverwendung des Fensterkontexts, Trennung von Status/Health/Start/Stop im MCP Runtime mit Telemetrie, providerunabhängige Modellwahl im Agent Pack). Validiert durch Repository-Regression, gezielte MCP-Runtime-/Workflow-/Lifecycle-/Agent-Pack-Tests sowie einen realen lokalen MCP-Runtime-Lifecycle-Lauf (Install, Status, Start, Health, Stop, erneuter Start) auf einem Wegwerf-Zielverzeichnis, einschließlich der realen Tool-Oberfläche und eines realen `ui_execute_workflow`-MCP-Aufrufs, der ohne deployte Desktop Control fail-closed abbricht. Ein realer Desktop-Control-Workflow gegen ein Live-Fenster, ein Live-Lauf der Agent-Pack-Modellwahl und ein vollständiger Zielsystemlauf wurden in diesem Zyklus nicht durchgeführt.

Diese Umfänge sind kumulative Nachweise und keine austauschbaren Gesamtfreigaben. Insbesondere wurde nach 2.4.0 kein neuer vollständiger Windows-Greenfield-Lauf auf einem leeren Zielsystem behauptet oder durchgeführt; ebenso wurde in 2.17 kein Restore der produktiven `webui.db` durchgeführt.

## Bekannte offene Punkte

- **Latenz-Tracing**: Es gibt weiterhin keine dedizierte Ende-zu-Ende-Zeitaufschlüsselung für OpenWebUI-Eingabe -> Prompt-/Tool-Aufbereitung -> LM-Studio-Request -> erstes Token. Der in 2.15 ergänzte LM-Studio-Runtime-Baseline-Check ersetzt kein vollständiges Tracing.
- **Memory-Request-Default**: OpenWebUI 0.11.3 besitzt keinen persistenten serverseitigen Standard für `features.memory=true`.
- **Produktionsdatenbank-Restore**: Das Online-Backup von `webui.db` ist real zielsystemvalidiert und das kontrollierte Restore acceptance-getestet; ein Restore der Produktionsdatenbank wurde nicht durchgeführt.
- **Desktop-Control-MCP-Anbindung**: mit 2.19.0 aktiviert (siehe Release-Notiz oben) als flache `ui_*`-Tool-Oberfläche auf dem bestehenden MCP Runtime; eine formale Entscheidung, ob dies hinter einer eigenen Capability/einem eigenen Profil gegated werden soll, statt dass jedes bereits an `server:mcp:ki-stack-mcp-runtime` gebundene Profil sie strukturell mit erhält, bleibt offen.
- **Bootstrap-Phase ohne PowerShell 7**: `Bootstrap-KIStackPowerShell7.ps1`, nur verwendet wenn PowerShell 7 selbst fehlt, besitzt weiterhin keine eigene Live-Heartbeat-Anzeige und schreibt stattdessen sein strukturiertes `.bootstrap.jsonl`-Diagnoselog.
