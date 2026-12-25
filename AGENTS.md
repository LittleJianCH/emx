# EMX development guide

EMX is a standalone Emacs 31.1+ package with a Node.js daemon. Do not assume
this checkout is a user's Emacs directory or the package their editor loads.
The editor renders structured sessions, reviews and native canvas pages;
agent CLIs run headless. Keep user configuration outside this repository.

## Layout

```text
lisp/agent/              shared agent support (see below)
  emx.el                standalone package-vc entry (:lisp-dir "lisp/agent")
  emx-build.el          on-demand build orchestration (bin/emx owns the build)
  emx-evil.el           optional buffer-local Evil integration
  agent-emx.el          required daemon client, session views and editor tools
  agent-emx-remote.el   host runtime install, -L transport, config and record relay
  agent-profiles.el     standalone subagent profile and quota threshold controls
  agent-runs.el         combined subagent runs and ratings grouped by profile and model
  backend/              individual backends, enabled via `emx-agents`
    agent-NAME.el       enabled-agent registration (all use :backend emx)
    pi/                 thin Pi RPC approval and direct MCP extension
    dsh/                DeepSeek Harness bridge plugin and profile patches
bin/emx                  minimal launcher: locate/build dist, import compiled CLI
emx/                     the emx daemon (TypeScript compiled on demand to generated dist/): protocol, sessions, backends
  cli/                   argument parsing, help, emacsclient transport, daemon/MCP dispatch
  backends/               Claude, Codex, dsh, Pi protocol adapters and native history
  usage/                 ledger, quotas (including Pi OpenCode Go), forecasts and live accounting
  mcp.ts                 stdio MCP client (requires daemon socket/session binding)
skills/NAME/SKILL.md     skills given to the agents Emacs starts (`agent-session-add-skill')
doc/                     architecture, protocol and collaboration notes
test/                    ERT suites, Node tests, fixtures and install smoke test
```

### Agent layer (`lisp/agent/`)

- `agent-session.el` — the core. A `cl-defstruct agent-session` plus backend generics
  (`agent-session-backend-start/send/steer/interrupt/stop/models/modes/commands/
  apply-settings/reconnect`). Owns the session buffer: transcript | footer (separator,
  approval and queued-message lines, prompt) | input area, all in one buffer. Blocks
  (user / text / tool / notice) are stored in a hash table and re-rendered in place.
  Also: turn folding, steering, queueing, completion, image attachments, mode-line,
  transient menu `agent-session-menu`, global prefix map on `C-c a`.
- `agent-session-table.el` — renders complete Markdown tables in replies after
  fontification, keeping cell faces and lining up CJK text.
- `backend/agent-{claude,codex,dsh,pi,agy}.el` — small registration modules, loaded
  only for `emx-agents`. All register `:backend emx`; no Lisp protocol adapters
  or migration switch remain. Defaults and execution policy are daemon config.
- `emx/backends/claude.ts` — Claude stream-json, approvals, live model/mode
  changes and resume for effort changes. Streams native JSONL history in pages,
  follows external clients, and resumes to catch up before sending. Native
  discovery reads bounded title/head/tail data, including Desktop worktrees.
  Background tasks keep the process alive across idle periods and defer restarts;
  completion wakes an accounted autonomous turn, with a 15-second wake guard.
- `emx/backends/codex.ts` — Codex app-server JSON-RPC, approvals, models and
  settings. Injects daemon MCP and preserves developer instructions. A saved
  thread restarts on editor tool changes; ephemeral children keep their process.
- `emx/backends/dsh.ts` — peer of `backend/dsh/emacs-bridge.mjs`, mounted by
  `emacs.yml` into dsh's sdk profile. Owns replay, settings, approvals, plan
  review and live usage. The plugin uses dsh internals (tested 0.2.0-rc.2);
  it gates non-read-only MCP calls in restricted presets and delegates Auto to
  dsh's reviewer. Credentials stay in dsh's own credentials file.
- `emx/backends/pi.ts` — Pi 1.3.0 RPC, filtered OpenCode Go models, live
  thinking/mode settings, native resume/fork and `agent_settled` completion.
  `backend/pi/emacs-extension.js` forwards every tool for daemon arbitration
  and registers direct Emacs MCP. Auto mode runs `agents.pi.autoAllowTools`
  (display-only editor tools) and contained workspace writes without asking,
  and routes everything else through `emx/daemon/guardian.ts`.
- `emx/daemon/guardian.ts` — unified approval reviewer for `guardian` mode
  across all backends (and Pi's `auto` mode), backed by a configurable warm
  harness worker (`reviewer` in `emx/config.json`, editable in `C-c a p`).
  Evidence distinguishes human instructions, scoped delegations and reports.
  Preserve the structured origin and task across echoes and restores. Only
  Claude and Pi can return one corrective denial per turn. Ambiguity,
  missing authority and service failures go to the user. Hibernation
  releases the session's reviewer worker.
- `emx/daemon/modes.ts` owns child permission bounds. `auto` and
  `guardian` share an execution level and preserve Guardian when paired.
  `emx/backends/capabilities.ts` describes each resolved protocol kind.
- `emx/backends/agy.ts` — Antigravity CLI (`agy acp`) over ACP JSON-RPC 2.0
  stdio: live model, thinking level (`thought_level`), and mode configuration,
  Emacs MCP injection, audited read-only MCP auto-approval, image attachments,
  streaming thoughts/tools/plans, `session/load` / `session/resume`, and
  `session/list` history discovery.
- `emx/backends/history.ts` — `sessions/history {agent, root}`: discover past
  Claude JSONL, Codex `thread/list`, dsh `sessions/list`, Pi JSONL, and agy
  `session/list` asynchronously on
  their owning host. Groups git worktrees and preserves each resume root.
- `agent-emx.el` — one client backend for every enabled agent. Connections own
  sockets; `agent-session` holds only view/client state. Events render into the
  existing UI API, with sequence cursors for disconnect/replay and earlier
  history. Hello restores live top-level views before children; native resume
  reuses live daemon sessions. Installed skills travel as backend-neutral
  session context and are inherited across backend boundaries. The struct removed its process slot and renamed state to client in
  phase 8: this is `restart_required`; never hot-reload that layout change.
- `agent-emx-remote.el` — content-addressed host runtime install and private
  `ssh -L` ControlMaster transport for all remote sessions. Node 18.17+ (or
  20.3+) is checked in the actual home-directory bootstrap. Repairs publish
  fresh generations behind a version pointer and retain existing installs.
  Timers only restore local
  forwards for connected hosts; install, ensure, root expansion, skills and
  uploads run on user action. Host config overrides executables only. Durable
  usage outboxes relay usage, quotas and run/rating rows with shared sequence
  acknowledgments. Local `runs/record` stores host and delivery identity, so
  replay is idempotent and ratings join by `(host, run)`. Children remain in
  the parent's daemon; cross-daemon list/read/ask and replies use Emacs as the
  hub. Tests simulate a host locally.
- `agent-remote.el` — shared ControlMaster lookup and input upload helpers.
  No reverse bridge, keeper, relay, per-session emx or byte-offset reattach.
- `agent-session-quick.el` — `C-c a q`: a one-shot request
  typed in the minibuffer runs in its own unshown session (Pi with
  DeepSeek flash by default, `agent-session-quick-settings`), with a hidden
  note asking for a short direct answer. When the turn ends the reply goes
  to the echo area and the session is killed; it is shown instead on a
  confirmation or questions, a reply longer than
  `agent-session-quick-echo-lines`, or an exit.
- `agent-session-list.el` — the session sidebar (live sessions + history per project),
  keyboard and mouse.
- `agent-ui.el` — editor methods defined by `agent-ui-defmethod`, exposed over
  the daemon's `editor/call`. Deferred results return immediately and are polled
  by the daemon. Definitions and private read-only classification go over
  `editor/tools`; method registration and module loads publish changes without
  filesystem stamps or a polling timer. The bare CLI retains `agent-ui-rpc`.
- `agent-collab.el` — editor-only collaboration: enrich user mentions from
  cached daemon wording and link child progress in the parent's tool block.
  `agent-emx` recovers daemon views, routes cross-daemon calls and answers; `agent-session` mirrors
  child asks in the parent's footer. `emx/daemon/collab.ts` owns `sessions`,
  the six `session_*` tools, handles, profiles, forks, children and persisted
  mailboxes. `session_wait` can consume direct child results and requires
  delegation rights. Keep it out of the read-only set.
  Policy is in `emx/config.json` plus `var/emx/config.json`, with no Lisp
  defcustom fallbacks. `agent-emx-config.el` caches display titles, executable
  names and input wording only. See `doc/subagents.md`.
- `agent-usage.el` — displays daemon quota snapshots and asynchronous reports.
  `emx/usage/` alone owns turn accounting, ledger writes, quota polls and
  forecasts, including while Emacs is disconnected. Commands come from effective
  agent config and the enabled agent list; `usage.pollInterval` owns cadence.
  Pi polls OpenCode Go's undocumented usage endpoint using a key obtained
  from Pi, never persisted: 5h / weekly forecasts, monthly allowance only.
  The editor retains durable pending upgrade entries and the transport used to
  forward acknowledged host usage and run/rating rows, plus one-time old-ledger
  conversion.
  `C-c a u` opens the report; `agent-usage-clear` stays unbound and confirmed.
  Subagent runs are logged separately by `collab.ts` in
  `var/emx/subagent-runs.jsonl` (one row per child, plus parent ratings).
  Host rows are relayed into the local log with a `host` label; local counter
  recovery and rating authorization only consider local rows.
  `agent-usage-restart-service` reconnects without stopping agents.
- `agent-profiles.el` — `C-c a p` opens a standalone local daemon profile page.
  It reads `collab/profiles {root}` using the invoking buffer's project root
  (or default-directory), remembers it for refresh and shows it in the header.
  Whole-profile and candidate switches use `collab/disable`, which mutates
  current policy in the daemon; candidate `disabledBy` lists matching entries.
  Exact default-model entries end in `profile:agent/`; named models may contain
  colons and slashes. Global and per-agent quota thresholds and a shortcut
  allowing an agent to exhaust its quota use `config/set`. Candidate editing,
  insertion, deletion and reordering write the full candidates array, preserving
  mode and effort; restoring defaults deletes the profile overlay. Model completion
  uses `agents/models` with configured models as fallback and accepts free text.
  The page uses pixel-aligned candidate and threshold tables with no buttons.
  `n`/`p` move rows, `TAB`/`S-TAB` switch profile groups, `M-up`/`M-down`
  (or `M-p`/`M-n`) reorder candidates, `SPC`/`x` toggle a candidate and `X`
  toggles the profile. `RET`/`e` edit the row, `a` inserts after it, `D`
  deletes and `R` restores defaults (both confirmed); threshold rows also
  accept `z` to exhaust quota. `?` shows help, `g` refreshes and `q` quits.
  Evil normal state adds `J`/`K` for reordering and `gr` for refresh.
  Profile descriptions appear in the echo area; `*` marks overrides and
  disabled groups are dimmed. Writes and refresh restore the logical row,
  following moved candidates and clamping indices when a row disappears.
- `agent-runs.el` — `C-c a U` opens local and relayed subagent runs and optional
  parent ratings from asynchronous `collab/runs`. Pixel-aligned groups summarize each
  profile and concrete model, with rated counts and mean scores; there is no
  per-run expansion.
  `r` cycles 7 days, 30 days (default) and all time; `g` refreshes while
  preserving logical rows. Native and Evil keys share the same commands.
- `agent-canvas.el` — `render` / `patch` methods: native pages built from JSON blocks
  (text, tables, SVG charts and diagrams, buttons that send prompts back to the session).
  An `elisp` block runs the agent's Lisp at point on every redraw (resize, theme change,
  `g`, state change); the public `agent-canvas-*` helpers give it page state kept across
  redraws, buttons, timers cancelled on redraw, and a way to message the session. `v`
  shows the source of the block at point. render / patch read and byte-compile elisp
  blocks before running them and return what they find as `warnings`. The `canvas_guide`
  method gives agents the how-to (kept in `agent-canvas--guide`) and the example pages in
  `lisp/agent/canvas-examples/` (snippets, not loaded or compiled; a test renders each one).
- `agent-review.el` — atomic reviews of a branch: `review_snapshot` pins base/head and
  lists hunks, the agent plans items, `review_build` checks every changed line is covered
  exactly once and shows a review buffer with a sidebar of items. The user selects lines
  and writes an annotation, which is sent with the selected code to a fork created
  when the review is built. The fork inherits the creator's conversation and answers
  with `review_reply`; the creator does not receive annotations. Git runs in the
  caller's root through its file handler, so remote projects need nothing on the host.
  The session command `/atomic-review [BRANCH|COMMIT|A..B]` resolves the refs and
  pins the snapshot in Emacs, then sends the agent its id (`review_snapshot {snapshot}`).
  Data lives under `var/reviews/` as Lisp data.  The workflow for agents is the
  `emacs-atomic-review` skill (`skills/`), which replaces the CLIs' web page
  `atomic-review` skill in the sessions Emacs starts.
- `emx.el` loads without any personal configuration or running daemon. Keep
  global leader bindings and config reload/update tools in user init files.

Agent identities select a protocol with `agents.<name>.backend` (default: name),
validated against the adapter registry. For example, `acme` can select `codex`
while keeping its own executable, history discovery, models and quota labels.
Configuration merges tracked `emx/config.json`, optional private
`site/emx/config.json`, then `var/emx/config.json`. The site layer ships in the
runtime manifest when present; host-local policy still overrides executables only.

The daemon injects MCP only into its own agent processes, never globally.
Its audited read-only set combines editor `:read-only` methods with
`sessions`, `session_read`, `session_rate` (it only appends to the run log)
and host `config_read`. These need no approval:
Claude gets exact `--allowedTools` entries, Codex per-tool
`mcp_servers.emacs.tools.<name>.approval_mode="approve"`, and dsh its bridge
gate. Never publish `readOnlyHint` in MCP definitions. Persistent Claude and
Codex sessions resume in a new process before sending after a set change;
children retain their original set. MCP capabilities follow the session's
profile, including daemon-side call checks. Stable tool sets within a role
preserve cache reuse; role capability boundaries take precedence over
cross-role fork cache sharing.
`emx mcp` requires `EMX_DAEMON_SOCKET` and `EMX_SESSION`, and uses
`mcp/hello`, `mcp/tools`, `mcp/call`. The legacy emacsclient MCP transport
is removed. Bare CLI commands use `emx/cli/emacsclient.ts` and temporary request/response
files through `agent-ui-rpc`; `emx/cli/main.ts` dispatches daemon and MCP commands.
Host `config_*` tools live only in `emx/daemon/config-files.ts`.
Editor calls and deferred polling use the attached daemon connection; MCP
clients cannot take over the editor role.

## Verifying changes

Run from the repository root. Use a recent Node with type stripping for
TypeScript tests. The editor test suite works without a personal init file;
optional Markdown, Evil and graphical tests skip if unavailable. Use `-L` to
expose optional libraries for additional coverage.

Install the pinned local build tools with `M-x emx-build`. Build and
check the daemon from the checkout (never use a global `tsc`):

```sh
node bin/emx build --install
node bin/emx daemon --manifest              # build on demand and print host manifest
emx/node_modules/.bin/tsc -p emx             # noEmit, includes test/emx
node --test test/emx/ test/emx-mcp-test.js test/emx-build-test.js
emacs -Q --batch -L lisp/agent -L test -l emx \
  --eval '(dolist (f (directory-files "test" nil "-test\\.el$")) (require (intern (file-name-base f))))' \
  -f ert-run-tests-batch-and-exit
sh test/emx-install.sh  # isolated package-vc cold build, echo and cache reuse
```

`emx/tsconfig.build.json` emits ESM ES2022 JavaScript with rewritten `.js`
imports. `bin/emx` invokes the local compiler into a temporary tree, copies
`config.json` and adds an ESM package marker, then atomically switches
`emx/dist` to a complete immutable generation (`emx/.dist-build-*`). A source
stamp skips unchanged builds; competing builders wait under a lock, and a
failed compile leaves dist intact. Dist and generations are generated and
git-ignored. Importers pin their resolved generation with a PID lease under
the publication lock. Publishing also handles real dist directories; cleanup
keeps the current, previous and live generations. Hosts receive only the
manifest's dist files, `bin/emx` and dsh plugins, and never need build tools.
Node 18.17+ (or 20.3+) is required by `AbortSignal.any`; tests themselves use
this machine's Node with type stripping. Set `EMX_NODE_MIN=/path/to/node`
to exercise the source-free runtime with the minimum Node binary. Tests run
daemons only on temp var dirs, never the default one. Quota poll tests use only
fake CLIs; batch Emacs integration tests set `usage.pollInterval` to 0 in temp config.

Add or update a regression test for every bug fix and UI behavior change. Backend protocol tests live under `test/emx/` and use fake CLIs only.
Use temporary var/history directories and fake CLIs. Keep the caller's HOME
except in tests specifically simulating a host or CLI home. Disable naming with
`collab.handleCommand: []` and `collab.agentHandleCommands: {}`, and set
`usage.pollInterval: 0` unless testing fake quota peers.

## Gotchas

- Never start an Emacs server from batch/test runs (`server-start` is guarded by
  `noninteractive`). A batch Emacs that grabs the default socket deletes it on exit and
  leaves the user's Emacs unreachable.
- Emacs handles `SIGALRM` itself, so `perl -e 'alarm N; exec ...'` does not time out a
  batch Emacs; kill it from a parent process instead.
- `json-parse-string` returns arrays as vectors: iterate with `seq-doseq`, not `dolist`.
  `json-serialize` returns unibyte UTF-8; write it with `no-conversion`.
- file-notify (kqueue on macOS) only delivers events through the GUI event loop; test it
  in the running Emacs, not in batch.
- Mouse highlighting merges adjacent text whose `mouse-face` values are `eq`; give each
  item its own value.
- Docstring lines must fit in 80 columns (byte-compiler warning).
- Codex `-c` TOML for the MCP env must not repeat keys.
- Synchronous network round trips on timers (e.g. VC refresh of remote buffers) freeze
  Emacs; keep remote work on demand.

## Conventions

- **Language.** Code comments, docstrings, commit messages and everything agent-facing
  (MCP instructions, tool and parameter descriptions, errors returned to agents) are in
  English. Text shown to the user in the UI (messages, labels, prompts, notices, page
  content) is in Chinese.
- **Commits.** Commit in small, coherent steps with English messages: a short imperative
  summary line, then a body explaining why. Never add `Co-Authored-By` or other agent
  attribution trailers. Git identity for this repo is `简 <chenhowe0529@gmail.com>`.
  Only push when the user asks, and check the outgoing commits for sensitive data
  (local paths, credentials, internal hosts) first.
- **Keys.** Provide native Emacs bindings. Keep Evil optional in `emx-evil.el`.
- **Backends.** Register new adapters in `lisp/agent/backend/agent-NAME.el`
  with `agent-session-define-agent` and `:backend emx`. Protocol adapters
  live under `emx/backends/`; `emx-agents` selects registrations at load time.
- **State.** Keep persistent user data outside package directories. Never
  commit build artifacts, private site settings, logs or session data.
- **Style.** Match the surrounding code: lexical-binding headers, `agent-session--`
  prefix for internals, comment density similar to nearby code.
