# lux-mux

`luxmux` is a tmux-style terminal multiplexer whose windows are shells
running on [lux](https://github.com/marcioapm/lux) Runs. Each window is one
Run: a container with a login shell, your repository cloned into it, and a
state volume that survives the Run being moved to another host. Detach,
close the laptop, attach again from another machine: the shells are still
there, screens included.

It is full-screen only: one window is shown at a time, with no panes and no
status bar. The window's identity is in your terminal's title
(`luxmux:<session> [2] name`).

## Install

```sh
go install github.com/marcioapm/lux-mux/cmd/luxmux@latest
```

luxmux signs in to lux the same way the lux CLI does: `~/.config/lux/config.toml`
(`url`, `api_key`, `tenant`), or `LUX_URL`, `LUX_API_KEY` and `LUX_TENANT`.
There is no separate login. A profile can name another lux, tenant or key
(see [Several luxes](#several-luxes-tenants-and-keys)).

## Quick start

```sh
luxmux config init        # writes ~/.config/luxmux/config.toml, commented
luxmux                    # attach the session "main", creating it
```

The first window starts at once and shows its Run's progress (queued,
pulling image, cloning, running) until the shell is ready.

The built-in profile, and the profile `luxmux config init` writes, use
`ghcr.io/marcioapm/luxmux:<version>` for a release binary and `:latest` for
development, pseudo-version or pre-release builds. It includes
Claude Code, OpenCode 1 and 2, Codex, Antigravity, Node 26, Python with uv,
common development tools, and ffmpeg, espeak-ng and edge-tts for video and narration; see the
[image guide](images/default/README.md) for pins, runtime defaults and builds.
A release's image is published by a workflow that starts with the release
tag; if `:<version>` cannot be pulled yet (or its build failed), luxmux does
not fall back by itself: set `image = "ghcr.io/marcioapm/luxmux:latest"`.
The GHCR package must be made public by its owner after its first push.
Until then, or for a light image without agents, set `image = "ubuntu:26.04"`
in `[profiles.default]`. No credentials are included in the image: pass keys
through profile `secrets` and allow the required provider hosts in `egress`.

| Command | |
| --- | --- |
| `luxmux` | attach the default session (`main`), or create it |
| `luxmux new [-s NAME] [-p PROFILE] [overrides]` | create a session and attach it; `-p` is its default profile |
| `luxmux new-window [-t NAME] [-n WINDOW] [-p PROFILE] [overrides]` | add a window to a session, attached or not |
| `luxmux attach [-t NAME]` | attach a session |
| `luxmux ls` | list sessions: windows, running Runs, spares |
| `luxmux info [-t NAME] [WINDOW] [--json]` | each window's Run: image, placement, times, cost, resources in use (see [Window info](#window-info)) |
| `luxmux kill-session -t NAME [-y]` | terminate the session's Runs (after asking) and forget it |
| `luxmux spares [--rm]` | list waiting warm spares (with their Run names); `--rm` terminates them |
| `luxmux config init [--force]` | write the example configuration |

`new` and `new-window` take a profile (`-p`) and overrides of it for that
window:

| Override | |
| --- | --- |
| `--repo URL[#BRANCH]` | a repository, repeatable; replaces the profile's repositories |
| `--branch B` \| `--ref R` | the branch or ref of the window's only repository (the profile's or one `--repo`) |
| `--image I`, `--pool P` | |
| `--size S` \| `--cpus N --memory M --disk D` | either replaces the other |
| `--secret NAME` | one more secret, repeatable; its value comes from where the profile's do |
| `--workdir W` | the shell's working directory |
| `--on-start C`, `--on-resume C` | the window's start and resume commands (see [below](#start-and-resume-commands-and-window-facts)) |

```sh
luxmux new -s api -p dev --repo https://github.com/example/api.git#feature-x
luxmux new-window -t api -n web --repo https://github.com/example/web.git
```

The window is checked with lux's dry run first: if lux refuses it, its
answer is printed and luxmux exits non-zero. One lux accepts but has no
capacity for right now is made anyway, after a warning, and waits for it.

`new -p` makes that profile the session's **default profile**, which
`C-b c` uses (without `-p`, `C-b c` uses `default_profile`). `new-window`
adds to session `main` unless given `-t`, from the session's default
profile unless given `-p`. If a luxmux has the session attached, it adopts
the new window from lux's event feed and shows a notice; the window you
are looking at stays. If none has it, `new-window` records the window in
the session's file, and the next attach shows it.

Detaching leaves every Run running. A shell's `exit` ends its Run (it is
terminated) and closes its window; the last window's exit ends the session.

## Keys

The prefix is `C-b` (configurable). Press it twice to send it to the shell.

| After the prefix | |
| --- | --- |
| `c` | new window from the session's default profile, no questions |
| `C` | new window through the dialog |
| `n` / `p` | next / previous window |
| `0`–`9` | select window |
| `l` | last window |
| `'` | select a window by index |
| `w` | window chooser |
| `,` | rename window |
| `&` | kill window (asks y/N; terminates its Run) |
| `r` | resume a stopped Run / relaunch an ended one |
| `s` | session chooser |
| `(` / `)` | previous / next session |
| `$` | rename this session |
| `i` | window info: the shown window's Run (see [Window info](#window-info)) |
| `d` | detach |
| `?` | key help |

Everything else you type goes to the shell immediately; bracketed paste
passes through untouched.

Programs that turn on the kitty keyboard protocol or xterm's
modifyOtherKeys (nvim, vim, fish and others do) make your terminal send the
prefix and the keys after it as escape sequences; luxmux recognises those
too, and pressing the prefix twice sends the program one prefix in the
same encoding. These keyboard modes are kept per window: switching to
another window, opening a prompt, help or a dialog, and detaching turn
them off in your terminal, and showing the window again turns its own
back on.

**The chooser** (`w`) lists windows with their state, image, size,
repository@branch (the first, and `+N` for N more) and age; arrows or `j`/`k` move, Enter switches, `/`
filters as you type, `,` renames, `x` kills (with confirmation), Esc or `q`
closes. The lower part previews the highlighted window's screen.

**Run names.** Each window's Run is named `<session>/<window>` on lux
(e.g. `work/api`), so `lux ls`, the lux console and `luxmux info` show it.
The Run is submitted with that name, and renaming the window (`C-b ,`, the
chooser's `,`) or the session (`$`) renames it. A waiting warm spare is
named `<session>/spare` and follows session renames without restarting its
workload; a window that claims it renames it once any older spare rename
has finished. Control characters become spaces and the name is cut to
lux's 200 bytes. Labels never change: a renamed session's Runs keep their
`luxmux-session` label (see below).

Renames are best effort and off the keyboard path. Each has a 5 s deadline,
queueing included, and at most eight rename calls run at once per lux URL
and tenant. A rename that fails stays recorded and is sent at the next
attach; a newer name given meanwhile is sent at once, but an unchanged
failure is not retried in a loop. Only HTTP 405, or 404 followed by a
successful GET of the Run, means lux cannot rename Runs; a 422 rejects that
one name only. One request per endpoint finds this out while others wait.
A lux from before Run renames keeps the names Runs were made with: luxmux
stops asking it and shows one notice, at the first rename you make there.
What luxmux learns about an endpoint is shared across the process by URL
and tenant (not credentials) and kept for at most 256 endpoints: an idle
entry expires after ten minutes, or is evicted least recently used first
when the table is full, and is then learned again; an entry in use is
never evicted, and a caller for a new endpoint waits while all 256 are in
use.

## Sessions inside luxmux

One luxmux shows one session at a time, and can move between them
without leaving the terminal.

**The session chooser** (`s`) has the window chooser's look and keys: one
row per session with its window count, whether another luxmux has it
attached (`elsewhere`; `here` marks this one, also starred), its default
profile and its age, and a live preview of the highlighted session's shown
window, read from that window's own lux with a restore attach that sends no
keys and does not resize it. Sessions are listed from every lux the
profiles and the session files name, as `luxmux ls` lists them. A session attached elsewhere is not attached for a preview:
it shows `attached elsewhere — preview unavailable`. `/` filters by name
or default profile, Enter switches, `,` renames, `x` kills (it asks, then
terminates that session's Runs, each on its own lux, as `kill-session`
does: a Run that cannot be terminated is named with its lux, and the
session's file, its leftovers included, is kept; the session attached
here, and one attached elsewhere, are refused), `n` opens a small
dialog for a new session: its name, its first window's profile and that
window's repositories and branches. The profile becomes the new session's
default; the window keeps the profile's image, size and secrets.

`(` and `)` switch to the previous and next session by name, wrapping
around, and skip those attached elsewhere, with a notice that says so.

**Switching** detaches the session shown as `d` does: its streams and the
event feed and listing of every lux it follows are closed, its Runs keep
running, its file is saved and its lock released. Then the other session's
lock is taken and it is attached as `luxmux attach -t` attaches it, from
every lux its file and the profiles name, each window on its own lux and
its shown window's screen restored from there. If that session cannot be
opened (another process took it in between, it is gone, or no lux answers
within 10 s), luxmux reattaches the one you were on from the state it just
saved, without waiting for lux, and says why. A warm-spare submit still in
flight is not waited for: the spare lux makes anyway is recorded the next
time that session is attached. Nor is the terminate of a leftover (a Run
the session could not terminate before): it goes on in the background,
and the session's file keeps the leftover until a later attach of that
session sees it ended.

**Renaming** (`$` for this session, `,` in the chooser) renames the
session's file. lux cannot change the labels of a Run, so the session's
Runs (and the windows it makes later) keep the `luxmux-session` label of
the name they were made under; `$XDG_STATE_HOME/luxmux/.renames.json`
maps the new name to it. The Runs' names do change: each becomes
`<new name>/<window>` (at once for the session attached here, at its next
attach for another). `ls`, `attach`, `new-window` and `kill-session`
follow the map, on every lux, and a session rebuilt from its Runs on
every lux after its file is gone gets its new name, as long as that map is
there. The old name stays taken
while those Runs live: `attach -t` with it says what it was renamed to,
and `new -s` refuses it. Once none of them is live (and no luxmux has the
session), both names are free again. On another machine (an empty state
directory) the session is found under its old name.

**Direct bindings** work without the prefix, and are off unless configured:

```toml
[keys.direct]
"alt-1" = "select 1"
"alt-n" = "next"
"alt-p" = "prev"
```

## Appearance

The dialog, key help and chooser use a calm slate/steel-blue palette that
adapts to light and dark terminals. Focus has a muted blue band; status
colours distinguish running, starting and stopped windows. Set `NO_COLOR`
to any non-empty value for monochrome, with reverse focus and bold headings.

## Profiles

`$XDG_CONFIG_HOME/luxmux/config.toml` (usually `~/.config/luxmux/config.toml`):

```toml
prefix = "C-b"
default_profile = "app"

[profiles.app]
image = "ghcr.io/example/dev:latest"
pool = "m"                     # omitted: your tenant's default pool
size = "m-2-arm64"             # shaped pools; or cpus/memory/disk on unshaped ones
repository = "https://github.com/example/app.git"
branch = "main"                # empty: the remote's HEAD
git_credential = "GITHUB_TOKEN"
shell = ["bash", "-l"]         # default: bash -l if the image has bash, else sh -l
env = { EDITOR = "vim" }
labels = { team = "example" }
secrets = ["NPM_TOKEN"]
secrets_from = "~/.config/luxmux/app.env"
workdir = "/workspace/repos/app"
persist_home = false           # /home/agent on a state volume; default: true only for luxmux's image
egress = ["github.com", "registry.npmjs.org"]   # lux denies egress by default
# unrestricted_network = true
warm_spare = false
on_start = 'cd "$LUXMUX_REPO_DIR" && make deps'   # the Run's first start
on_resume = 'cd "$LUXMUX_REPO_DIR" && make warm'  # each later placement
```

For several repositories in one window, give a list instead:

```toml
[profiles.stack]
image = "ghcr.io/example/dev:latest"
git_credential = "GITHUB_TOKEN"
repositories = [
  { url = "https://github.com/example/api.git", branch = "main" },
  { url = "https://github.com/example/web.git", ref = "v2", name = "web", path = "/workspace/web" },
]
```

Each entry takes `url`, `branch` or `ref`, `name` (default: from the URL)
and `path` (default: `/workspace/repos/<name>`), and `git_credential` when
it is not the profile's. Names must differ, and each checkout needs a
directory of its own: two paths that are equal, or one inside the other,
are a configuration error. `repository`, `branch` and `ref` are the
one-repository shorthand: a profile has one form or the other.

Each window's Run is a generic tty workload running the profile's shell,
with a state volume at `/workspace`; the repositories are cloned there, and
the first one's checkout is the shell's working directory. For
luxmux's default image (`ghcr.io/marcioapm/luxmux`, any tag), the Run also
has a state volume at `/home/agent`, the image's `agent` HOME, so agent
configuration and sessions survive moves too. Other images get it only with
`persist_home = true` (their `USER`'s home must then be `/home/agent`);
`persist_home = false` turns it off for the default image.

Secret values come from the `secrets_from` .env file, else from the
environment variable of the same name, as with `lux run`. They are sent
with the submit and never written anywhere by luxmux.

**The dialog** (`C`) starts from a profile and lets you edit the image,
pool, size (the pool's sizes, read from lux; cpus/memory/disk on an
unshaped pool), the repositories (a URL and branch per row; `+ add
repository` adds a row, Ctrl-X removes the one you are on), offers the warm
spare (off by default) and to make the window's profile the session's
default for `C-b c` (off by default), and can save the result as a new
profile. It is checked with
lux's dry run first, and anything that would keep it from starting now is
shown before you create it. Under the profile it shows, read-only, the lux
and tenant the profile's windows are made on (`lux.example.com · tenant
example`), and its pools are that lux's.

## Several luxes, tenants and keys

Each profile may name the lux its windows live on, its tenant, and where
its API key is; each one left out is the lux CLI configuration's:

```toml
[profiles.example]
image = "ghcr.io/example/dev:latest"
lux_url = "https://lux.example.com"
tenant = "example"
api_key_env = "EXAMPLE_LUX_API_KEY"     # the key is read from this environment variable…
# api_key_file = "~/.config/luxmux/example.key"   # …or from this file, mode 0600
pool = "example-pool"
```

With both `api_key_env` and `api_key_file`, the variable wins when it is
set. With neither, the key is the lux CLI's (`api_key`, `LUX_API_KEY`).

- `luxmux new -p` and `new-window -p` check and submit on the profile's lux.
- Each window remembers its lux; attaching, resuming, terminating and its
  warm spares go through that lux, with its key and tenant.
- One event stream is kept per distinct lux (URL, tenant and key source),
  shared by its windows; windows `new-window` makes are adopted from every
  lux the configuration's profiles name.
- `luxmux attach` of a session whose file is gone rebuilds it from every
  lux the profiles name. A lux that does not answer is named on stderr;
  the other luxes' windows work, and its windows are added once it
  answers. In a session whose file has them, its windows show `endpoint
  unreachable` until it does; a lux that answers 401 or 403 shows `endpoint
  refused the key` instead.
- A window whose key cannot be read now (its variable unset in this shell,
  its file unreadable) waits, saying why, and attaches once it can. Closing
  it, or `r`, keeps its Run (and the window) with a notice until the key is
  back: the Run cannot be terminated without it.
- A Run luxmux cannot terminate (its lux refuses the key, or does not
  answer) is never forgotten: closing its window keeps the window, with a
  notice; a Run `r` replaced, or a spare, stays in the session file and is
  terminated by a later attach. When the last window closes, such spares
  keep the session file, and `luxmux` names them on exit.
- `luxmux ls`, `kill-session` and `spares`, and the session chooser, go
  across every lux, and say which one did not answer. Each lux gets 10 s to
  list; one that does not answer costs a command that and no more.
  `kill-session` (and the chooser's `x`) exits non-zero, keeping the
  session file, when a terminate fails, naming each Run and its lux, or
  when a lux it has windows on did not answer; of a session with no file,
  when a lux it could not list may still hold Runs.
- The chooser marks with `@` a window on a lux other than the lux CLI's,
  and names that lux above the preview.

Security:

- **A key is never written in `config.toml`**: `api_key` in a profile, or
  at the top level as the lux CLI's own file has it, is refused, pointing to
  `api_key_env` and `api_key_file`. An unknown key is named by its path and
  line, without the line's text.
- **`api_key_file` must be a regular file of yours, readable by you only**
  (mode `0600` or `0400`): a file group or others may read is refused, with
  the `chmod` that fixes it, as are another user's file, a directory and a
  FIFO. A symlink is followed: its target is what is checked. Its first
  line is the key.
- **The key is never stored or shown**: the session file records a window's
  lux as its URL, tenant and the *name* of the variable or file the key
  comes from; luxmux writes no logs, and its notices, errors, labels and
  screens name a lux the same way. A URL with credentials in it is refused.

## Start and resume commands, and window facts

A profile can run a command in the window before its prompt:

```toml
[profiles.app]
repository = "https://github.com/example/app.git"
branch = "feature-x"
secrets = ["ANTHROPIC_API_KEY", "GITHUB_TOKEN"]
on_start  = 'cd "$LUXMUX_REPO_DIR" && claude "Continue the work on $LUXMUX_BRANCH"'
on_resume = 'cd "$LUXMUX_REPO_DIR" && claude --continue'
```

- `on_start` runs once, on the Run's first start. `on_resume` runs on each
  later placement: a move, a drain, a resume. Neither runs when luxmux
  attaches again to the same shell (a reconnect, a new luxmux process),
  because no process starts then.
- Both run before the shell, as a child `sh -c "$command"` of the window's
  start wrapper, on the window's terminal, so their output is on the screen
  and in its scrollback. They are not run by the shell you get: a `cd`,
  an `export` or a `set` in a hook does not carry over to the prompt.
  They see the profile's `env` and secrets, and every variable below, and
  start in the Run's working directory (`LUXMUX_WORKDIR`). A command that
  exits non-zero prints one line (`luxmux: on_start exited with status N;
  starting the shell`), and the shell starts as usual.
- The dialog has an `on start` and an `on resume` field, saved by "save as
  profile". `luxmux new` and `new-window` take `--on-start` and
  `--on-resume`.

The window's command is a small POSIX `sh` start wrapper that ends by
exec'ing the shell, either the profile's `shell` or `bash -l` (`sh -l` when
the image has no bash). lux's `init.script` is not used: its output goes
to the Run's log, not the window, and a failing init fails the Run. A
profile without commands gets the wrapper too, for the variables. It prints
nothing, and the shell starts as before. Start and resume are told apart
by a marker on the state volume, `/workspace/.luxmux/started`, written
just **before** `on_start` runs. `on_start` is attempted at most once: if
it fails, or the Run moves or stops while it runs, it is not run again;
the next placement runs `on_resume`. Make `on_resume` tolerate a start
that did not finish, or have `on_start` leave its own marker.

`LUXMUX_DISK` and `LUXMUX_BRANCH_CHECKED_OUT` come from `df` (or `stat`)
and `git`. The optional probes run in their own process group (started
with `setsid`) under a shared 1 s deadline, enforced by a shell watchdog
(no `timeout` utility is needed). At the deadline the whole group is
killed, including anything a probe forked, and both facts are empty; the
prompt does not wait for the killed probes. A probe that cannot be killed
(`df` stuck on a dead network mount) is left behind as an orphan and
reaped by init if it ever exits. Without `setsid` both facts are empty;
util-linux and BusyBox both provide it.
Earlier versions kept probe results in `$TMPDIR/.luxmux-probe.<pid>`;
a placement removes any of those left by a dead wrapper of the same user.
Hooks are never timed out.

With `warm_spare`, a spare's Run starts before any window takes it, so
`on_start` runs in the spare (that is what makes it warm). Its output is in
the spare's screen, and the window that takes it shows it on attach; it
does not run again. The commands are part of the spare's spec key, so a
spare is only taken by a window with the same commands.

| Variable | |
| --- | --- |
| `LUXMUX_SESSION` | the session's lux label: the name its Runs were made under (a renamed session keeps its original name here) |
| `LUXMUX_PROFILE`, `LUXMUX_IMAGE`, `LUXMUX_POOL`, `LUXMUX_SIZE` | as asked (`LUXMUX_SIZE` only on a shaped pool) |
| `LUXMUX_REPOSITORY`, `LUXMUX_BRANCH`, `LUXMUX_REPO_NAME`, `LUXMUX_REPO_DIR` | the first repository; `LUXMUX_BRANCH` as asked, empty for the remote's HEAD |
| `LUXMUX_WORKDIR` | the shell's working directory |
| `LUXMUX_REPOSITORIES` | one `name<TAB>url<TAB>branch<TAB>path` line per repository; a profile whose list would exceed 120 KiB is refused (Linux limits one environment string to 128 KiB) |
| `LUXMUX_CPU` | the cgroup's CPU quota (`2`, `0.5`); empty when unlimited or unknown |
| `LUXMUX_MEMORY` | the cgroup's memory limit in bytes; empty when unlimited or unknown |
| `LUXMUX_DISK` | the size of the `/workspace` volume in bytes |
| `LUXMUX_BRANCH_CHECKED_OUT` | the branch checked out in `LUXMUX_REPO_DIR` (a short sha when detached); empty without a checkout or git |
| `LUXMUX_START` | `start` on the Run's first start, `resume` after |
| `LUXMUX_RUN_ID` | the Run's id (`LUX_RUN_ID`) |
| `LUXMUX_WINDOW` | the window's name: in the env file only (see below) |

The first group is in the Run's spec, so it survives moves. The wrapper
computes `LUXMUX_CPU` through `LUXMUX_RUN_ID` on every placement.
All of them are written to `/workspace/.luxmux/env` (mode 0644, replaced
atomically, shell-quoted), so `lux exec`, nested shells and agents can
`source` it. `LUXMUX_WINDOW` is in that file only. A spare has no window
until one takes it, and a window can be renamed (`C-b ,`), so a value in
the spec, or in a running shell's environment, would be wrong. luxmux
writes the name with lux's exec API when the window attaches and when it
is renamed (best effort, 5 s each; one that fails is tried again at the
next attach). Both writers (the wrapper on each placement, the name write
over exec) take an exclusive `flock` on `/workspace/.luxmux/env.lock`, wait
at most 2 s for it, and regenerate the whole file from the current facts
(`facts.sh`) and name (`window.sh`); a crashed writer's lock is released by
the kernel. An image without `flock(1)` gets no env file, the variables
are still in the shell's environment. Secrets are never in these
variables or in the file: a profile cannot name a secret or an `env` entry
after one of them, nor a secret named after a variable lux sets in every
Run (`LUX_RUN_ID`, `LUX_EPOCH`, `LUX_INPUTS`, `LUX_SERVICE_*`). Other
`LUX_` names, such as `LUX_API_KEY` for the lux CLI in a window, are
ordinary secrets.

## Window info

`C-b i` shows the shown window's Run, read from that window's own lux, in
a dialog like the key help; `luxmux info` prints the same for a session's
windows. Inside a shell, the same facts that do not need lux are in the
`LUXMUX_*` variables and `/workspace/.luxmux/env` (see [window
facts](#start-and-resume-commands-and-window-facts)).

A field lux does not report is left out, never shown as zero; a cost lux
reports as `complete` or `final` is shown even when it is zero
(`0.00 USD`). The sources
(lux v0.1.30, `GET /v1/runs/{id}` unless said):

| Section | Field | From |
| --- | --- | --- |
| Window | window, profile, session, lux | luxmux's session file; the lux as its host and tenant, never its key or where the key is read from |
| Run | name, state, created, submitted by | `name`, `state`/`stateReason`, `createdAt`, `submittedBy` (key name, else id; email) |
| | labels | `labels`, without `app=luxmux` and luxmux's own `luxmux-*` labels (their facts are fields here) |
| Image | ref, resolved | `spec.image.ref`; `image.imageId`, which lux reports for a built image only (none for a pulled ref) |
| Placement | pool, size, asked, effective | `pool`; `sizing.resolved` and `sizing.requested` on a shaped pool, else `luxmux-resources` (asked) and `spec.resources` (effective) |
| | host, epoch | `host`, `epoch`; moves are `epoch − 1`: lux counts every placement in it |
| Timing | stage | `stage`, `stageReason`, `stageSince` |
| | uptime, runtime | from `runtimeSince` (this placement), `runtimeSeconds` (all placements) |
| | waiting, starting | `placementWaitSeconds` (for a host), `placementStartSeconds` (on it) |
| Workload | repositories, workdir | `spec.git.repositories` (URLs without passwords or tokens; an SSH login such as `git@` is kept), `spec.workload.workdir` |
| Access | egress, secrets | `spec.network` (unrestricted, an allow list, or none); the names in `secrets`, never a value |
| Cost | so far | `GET /v1/runs/{id}/cost`: its status and per-currency totals; left out while lux has none (`pending`, or a zero not yet `complete`/`final`) |
| Resume | resumable, snapshot, blockers | `resumable` and `resume` (lux sends it for a stopped, lost, failed or succeeded Run) |
| In use | cpu, memory, disk | read inside the running Run (below) |

lux v0.1.30 has no usage endpoint, so resources in use are read inside
the Run with lux's exec API: one fixed POSIX `sh` script reads the
cgroup v2 files `cpu.max`, `cpu.stat` (`usage_usec`), `memory.max` and
`memory.current`, or on a cgroup v1 host, for each one missing, the v1
file instead: `cpu.cfs_quota_us`/`cpu.cfs_period_us` (`-1` is no limit),
`cpuacct.usage`, `memory.limit_in_bytes` (its huge default is no limit)
and `memory.usage_in_bytes`;
and `df -Pk /workspace`. It needs nothing but `sh` and
`df` (BusyBox's do), uses no `timeout(1)`, and luxmux ends it after 3 s.
CPU in use is a rate: the usage between two readings over the time
between them, so it is `—` until the second reading. The section is left
out while the Run is not running, when the exec fails or the image lacks
the tools; at most one exec per window is in flight.

**The dialog** paints at once from what luxmux knows (window, profile,
Run, lux), then fills in, and reads again every 3 s while it is open. Its
reads never hold up the keyboard, the screen or the windows: each runs in
the background, one at a time, within 5 s for the Run and its cost and
3 s for the exec. Closing the dialog, another window being shown,
detaching or the session ending stops the read in flight, and an answer
that comes after is dropped. A read that fails says so in one line
(`lux unreachable (host · tenant)`, `lux refused the key (…)`) and keeps
the last values, with their age. It scrolls (↑↓, PgUp/PgDn) on a small
terminal; Esc, `q` or `C-b i` closes it.

**`luxmux info [-t NAME] [WINDOW] [--json]`** prints every window of the
session in window order, or one: `WINDOW` is an index or a name (a
number that is no window's index is taken as a name: `luxmux info 7`
finds a window named `7`). Without
`-t` it is the session of the window it runs in (`$LUXMUX_SESSION`, a
renamed session found by its Runs' label), else `main`. Each window is
read from its own lux, all within 10 s: up to 8 windows' Runs are read
at once (5 s each at most) and, apart, up to 8 resources execs run at
once (3 s each at most), so an exec that hangs never holds up the next
window's read; with many windows, the last start with what is left of
the 10 s. A lux that does not answer marks
its windows `unreachable`, the others still print, and the exit status is
1 when any window could not be read, or (for a session rebuilt from its
Runs, with no session file) when a lux could not be listed. The text is
`key  value` lines in the sections above.

`--json` prints one object with `snake_case` keys. `index`, `name`,
`session` and `endpoint` are always there; any other field is left out
when unknown. `name` is the window's name in luxmux; `run.name` is the
Run's name on lux (`<session>/<window>`, see **Run names** under
[Keys](#keys)), as is the `name` line of the text's Run section. Numbers
are numbers (bytes, cores, seconds; cost amounts as lux's decimals), times
in RFC 3339 UTC:

```
{ "schema_version": 1, "session": "work", "windows": [ {
    "index", "name", "profile", "session", "session_label", "endpoint", "run_id",
    "problem": "unreachable" | "refused" | "not_found" | "no_key", "error", "fetched_at",
    "run":       { "name", "state", "state_reason", "labels", "submitted_by": { "key", "email", "revoked" }, "created_at" },
    "image":     { "ref", "resolved" },
    "placement": { "pool", "size", "asked", "effective", "host", "epoch", "moves" },
    "timing":    { "stage", "stage_reason", "stage_since", "placement_since", "uptime_seconds",
                   "runtime_seconds", "waiting_seconds", "starting_seconds" },
    "workload":  { "repositories": [ { "name", "url", "ref", "path" } ], "workdir" },
    "egress":    { "policy": "unrestricted" | "allowlist" | "deny", "allow" },
    "secrets":   [ names ],
    "cost":      { "status", "totals": [ { "currency", "amount", "final", "estimate" } ] },
    "resume":    { "resumable", "snapshot", "uploaded", "on_hosts", "secrets", "secrets_held", "blockers" },
    "resources": { "cpus", "cpu_limit", "memory_bytes", "memory_limit_bytes", "disk_bytes", "disk_size_bytes" }
} ] }
```

`asked` and `effective` have `size`, `cpus`, `memory_bytes` and
`disk_bytes`. `schema_version` changes only when a field is removed or
changes meaning; new fields keep it.

## Moves and reconnects

Each window follows its Run on its own:

- **A dropped stream** (a network blip, the laptop sleeping) while the Run
  runs on the same host: luxmux attaches again, with backoff, and the
  screen is restored. It is the same shell.
- **A move** (the Run is drained, migrated or resumed elsewhere): the
  window shows `reconnecting… (<stage>)` and attaches when the Run is
  running again. That is a **fresh shell** in a new container: the files in
  `/workspace` are restored, running processes are not.
- **Stopped for its secrets, or lost** (lux keeps secret values in memory
  only; a lost Run's host stopped answering): luxmux resumes the Run with
  the values of the secrets lux lists for it, then attaches.
- **Stopped by a person** (`lux stop`, the console): luxmux does not undo
  that. The window shows `stopped by <reason> — r resume, & close`.
- **Ended for good** (terminated, failed for a reason of lux's such as
  `timeout`): the window shows why, and offers `r` to relaunch a fresh Run
  of the same profile in that slot or `&` to close it.
- **The shell exited** (lux reports the Run succeeded, or failed with
  `exit code N` after its stream said the workload exited): the window
  closes and its Run is terminated.

## Screens and scrollback

The shown window's output goes to your terminal as it arrives, unmodified,
so your terminal's own scrollback has it. Every window also keeps an
emulator of its screen; switching to a window repaints your terminal from
it (the screen, colours, cursor, and the modes its program set). The
history of a window you switch to is **not** pushed into your terminal's
scrollback, to avoid flooding it; when a new luxmux process attaches, lux's
restore snapshot of the window shown at that moment, including up to 2000
lines of history, does go to your terminal. There is no copy mode.

Backpressure: luxmux never slows a window's stream down for its emulator,
and never makes the keyboard wait for your terminal. The shown window's
output is queued for your terminal unchanged; keys go to the shell while
your terminal (or the link to it) is busy, and `C-b d` detaches even when
it takes nothing. Each window's emulator may lag its stream by up to
8 MiB. Past that (a flood of CJK, combining marks or truecolour can be
parsed slower than it arrives), luxmux drops that window's queued output,
resets its emulator and marks it stale. The next time a stale window is
switched to or previewed, or the window you are looking at is drawn again
in full (help or a dialog closed over it, your terminal caught up), luxmux
attaches it again with restore (no sooner than 2 s after its last attach)
and lux's snapshot rebuilds its screen. A stream that lux or the network
ends is attached again after 250 ms; while streams keep ending within 10 s
of attaching, that wait doubles, up to 2 s. A notice or prompt over the
window you are looking at is drawn and erased on the bottom row only: your
terminal has received all of its output anyway. Each window has one writer
of keys, so they reach the shell in the order typed. Keys typed while a
window's stream is down (a refresh, a reconnect) are kept, up to 64 KiB per
window, and sent in order once it is up again; past that the oldest are
dropped, with a notice. A refresh closes the stream with the websocket close
handshake, so keys sent before it arrive exactly once. When lux or the
network ends a stream, keys already sent on it but not yet read by lux can
be lost: the stream has no acknowledgement. Keys kept while the Run moves to
a new placement were meant for the old shell: they are discarded, with a
notice, not typed into the fresh one.

If your terminal (or the link to it) cannot keep up, up to 4 MiB of the
shown window's output waits for it; past that, luxmux drops what waits
and, once the terminal took the rest, repaints the window from its
emulator: you miss scrolled-by output in your terminal's scrollback, never
the screen's state, and lux never drops the stream for it.

lux attaches at most 200×500: a larger terminal shows each window in its
top-left 200 rows and 500 columns.

A host whose lux-shim predates restore sends no snapshot: the window starts
blank, and luxmux asks the shell to redraw its prompt. So does a host with
restore whose screen was too large to snapshot.

## Warm spares

With `warm_spare = true`, luxmux keeps one extra started Run of that
profile on the profile's lux, labelled as a spare (with a hash of the
Run's spec); the same spec on two luxes keeps a spare on each. A new window
whose spec and lux are the same takes it at once and a replacement is started; a
window from the dialog with an edited spec gets a Run of its own, and a
spare is kept for it only if it was saved as a profile. A spare found
stopped or ended when claimed is terminated and replaced. **A spare is a running Run and is
billed while it waits**: enable it only where instant windows are worth
that. `kill-session` and `luxmux spares --rm` terminate spares; the
session's last window closing does too.

A spare recorded for a spec no configured warm-spare profile has any more
(the profile was edited, or warm_spare turned off, on that lux) can never be
taken. On attach luxmux terminates it. **Upgrading luxmux can change every
profile's spec** (the window's start command is part of it), so the first
attach after an upgrade replaces each session's spares. Each old spare is
first recorded in the session file as a leftover, then terminated, and
forgotten once lux confirms. One that cannot be terminated (its lux down,
its key refused) shows a `cannot terminate` notice, stays recorded, and is
tried again at the next attach. Spares of
sessions you do not attach again are not touched: `luxmux spares --rm`
removes them.

## Sessions and local state

A session's window order, names, each window's lux and spare claims are kept in
`$XDG_STATE_HOME/luxmux/<session>.json` (`~/.local/state/luxmux/`). Every
Run is also labelled `luxmux-session=<session>` and
`luxmux-profile=<profile>` (and `app=luxmux`), so when that file is gone —
another machine, a cleaned home directory — `luxmux attach -t NAME`
rebuilds the session from lux: its non-terminated Runs, ordered by
creation, each with its Run's spec (all its repositories included). A
window's size, cpus, memory and disk come from what it asked
(`luxmux-resources`, e.g. `cpus=4`, or lux's `sizing.requested` on a
shaped pool), never from the defaults lux fills in. A window takes its
name from its Run's name when that is `<session>/<window>` for the
session's name or its Runs' label (split at the first `/`, so a window
name may hold one): a name you set on lux by hand in that form is
honoured, and a Run named otherwise keeps its name and gives its window
the profile's name (or the name `new-window -n` gave). The rest of the
rebuild is lossy: the session's default profile is forgotten, and of
several spares of one spec the newest is taken to be the waiting one. A
Run still named as luxmux named Runs before (`luxmux-<session>`) is
renamed to `<session>/<window>` when its window attaches.

One luxmux process attaches a session at a time: a second `luxmux attach`
of an attached session fails, naming the process that has it. Switching
sessions inside luxmux (see [Sessions inside luxmux](#sessions-inside-luxmux))
moves that lock.

## Development

```sh
make build   # bin/luxmux
make test    # go test -race ./...
make lint    # gofmt and go vet
```

The tests run against a fake luxd (`internal/fakelux`) whose attach
streams are backed by in-process terminals; the end-to-end test drives
`luxmux` in a pty with local shells behind it.

## License

lux-mux is source-available under the [Elastic License 2.0](LICENSE) (ELv2).
Copyright 2026 The lux-mux authors. It is not an OSI-approved open-source license.

Personal use, internal business use, modification, and redistribution are
permitted subject to the license. For example, using lux-mux as internal
infrastructure for a noncompeting commercial application is permitted. Providing
lux-mux to third parties as a hosted or managed service that gives users access
to a substantial set of its features or functionality is not permitted. For
example, hosting lux-mux and giving customers access to a substantial set of its
features as a hosted or managed terminal service falls within this restriction.

ELv2 also prohibits circumventing license-key functionality or removing or
obscuring licensing, copyright, or other notices. It does not impose a general
ban on commercial redistribution or selling self-hosted derivatives.

This summary does not change the terms; the full [license](LICENSE) governs.
Third-party components retain their own licenses. For separate permission to
provide a hosted or managed service covered by the restriction, contact the
maintainer.
