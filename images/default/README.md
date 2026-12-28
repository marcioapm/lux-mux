# The default luxmux image

`ghcr.io/marcioapm/luxmux` is the image luxmux's built-in profile runs: a
login shell with the usual development tools, video and speech tools and
five coding agents preinstalled, for `linux/amd64` and `linux/arm64`.

| | |
| --- | --- |
| Base | `ubuntu:26.04`, pinned by digest (`UBUNTU_DIGEST`) |
| Agents | Claude Code `2.1.358`, OpenCode `1.19.6` (`opencode`) and `2.6.7` (`opencode2`), Codex `0.180.0`, Antigravity CLI `1.6.4` (`agy`) |
| Runtimes | Node.js `26.15.1`, Python 3.14 with `python3-venv`, uv `0.14.0` |
| Tools | bash, git, gh, curl, openssh-client, ripgrep, fd, jq, less, vim, nano, zip/unzip, xz, procps, iproute2, build-essential, pkgconf |
| Video and speech | ffmpeg and ffprobe (with `libx264`, `drawtext`, `subtitles`/`ass`, `overlay`), `fonts-dejavu-core`, espeak-ng, edge-tts `7.4.3` |
| Locales | `C.UTF-8`, `en_US.UTF-8` (the default), tzdata |
| User | `agent`, uid/gid 1000, home `/home/agent` |

Every version is a build `ARG` in the [Dockerfile](Dockerfile). Node and uv
come from their official release archives and gh from GitHub's apt
repository; each download is checked against a hash pinned there. agy is
Google's release archive, checked the same way, in `/usr/local/bin`; its
installer only ever takes the latest release. The other agents
are installed with `npm install --global`, as each vendor documents, into
`/opt/npm` (on `PATH`), except OpenCode 2: its package also has an `opencode`
command, so it is in `/opt/opencode2`, with only `opencode2` linked into
`/opt/npm/bin`. On amd64 both OpenCodes need a CPU with AVX2. ffmpeg, espeak-ng and the fonts are Ubuntu packages;
edge-tts is a `uv tool` venv in `/opt/uv-tools` with `edge-tts` and
`edge-playback` in `/usr/local/bin`. edge-tts needs network access to
Microsoft's speech service (and that host in the profile's `egress`);
espeak-ng is the offline fallback.

## How it fits lux

- **The workload user.** lux runs the workload as the image's `USER` unless
  the spec names one, and sets `HOME` from that user's `/etc/passwd` entry,
  not from the image's `ENV`. Here that is `agent`, home `/home/agent`.
  (Ubuntu's own uid-1000 user `ubuntu` is removed so uid 1000 is `agent`.)
- **The home is on a state volume.** For this image luxmux gives every
  window's Run state volumes at `/workspace` and at `/home/agent` (a
  profile's `persist_home = false` drops the second), so `~/.claude`,
  `~/.codex`, `~/.local/share/opencode`, `~/.config/gh` and shell history
  survive a move to another host. lux hands a fresh volume's root to the
  workload user.
- **The CLIs are outside the home.** `/opt/npm`, `/opt/opencode2`,
  `/opt/uv-tools` and `/usr/local/bin/agy` belong
  to the image, so an empty or restored home never loses or shadows them.
  They are root-owned and `agent` has no `sudo`, so a plain
  `npm install -g` fails with `EACCES`; install global packages into the
  home instead with
  `npm install -g --prefix ~/.local <package>`. Ubuntu's `~/.profile` puts
  `~/.local/bin` on the login shell's `PATH` once it exists (open a new
  window, or `exec bash -l`), and it lives on the home volume.
- **Caches are outside the home.** `XDG_CACHE_HOME=/tmp/agent-cache`,
  `NPM_CONFIG_CACHE=/tmp/agent-cache/npm` and
  `UV_CACHE_DIR=/tmp/agent-cache/uv` keep npm, uv, pip and other XDG caches
  in the container's writable layer, which is discarded on stop, instead of
  in `~/.cache` and `~/.npm`, which the home volume would export and upload
  on every stop. Agent configuration and sessions (`~/.claude`, `~/.codex`,
  `~/.local/share/opencode`, `~/.config`) stay in the home. A profile's
  `env` can point any of these back into the home.
- **Building on this image.** The cache variables apply to your build steps
  too, so a `RUN` as root (`npm install -g`, `uv pip install`, …) leaves a
  root-owned `/tmp/agent-cache` in your image, and `agent` then gets `EACCES`
  at run time. End such a step by removing it:

  ```dockerfile
  USER root
  RUN npm install -g some-tool && rm -rf /tmp/agent-cache
  USER agent
  ```
- **`/.lux`** is lux's and not in the image: the shim at `/.lux/bin/lux-shim`,
  its runtime volume at `/.lux/run`, file secrets on a tmpfs at
  `/.lux/secrets` and service sockets at `/.lux/services`.
- **Requirements of a lux image** that this one meets: `/bin/sh` (`lux exec`
  and the bundling behind `lux push` run it), `bash` for luxmux's login
  shell, `git` for checkouts and `lux push`, and coreutils.
- **Not included:** nested containers (`sandbox.nestedContainers`) need an
  engine, `fuse-overlayfs` and `newuidmap`; the [coder image](../coder/README.md)
  has them (rootless Podman), or build on this image.

## OpenCode's plugin dependencies

On every start OpenCode (1.19.6) installs `@opencode-ai/plugin@<its version>`
into `~/.config/opencode`, in its own process with npm's installer, unless
`node_modules` exists there and `package-lock.json` locks that package. No
setting or environment variable turns this off, and `OPENCODE_CONFIG_DIR` adds
a directory without removing `~/.config/opencode`. In a fresh home the install
ran in every Run: it kept OpenCode's only JavaScript thread busy for minutes
(prompts waited behind it) and, in about one cold start in five on 1 CPU,
grew to the memory limit and the Run was OOM-killed.

The image installs that dependency set at build time instead:

- `opencode-config/package.json` and `package-lock.json` are exactly what
  OpenCode's own install writes for `OPENCODE_VERSION` (all platforms' optional
  packages; npm picks the build's). The build runs `npm ci` from them into
  `/opt/opencode-config/node_modules`, root-owned, without install scripts, as
  OpenCode does, and fails if the lockfile's `@opencode-ai/plugin` is not
  `OPENCODE_VERSION`.
- `~/.config/opencode` in the image (and in `/etc/skel`) holds
  `package.json`, `package-lock.json`, the `.gitignore` OpenCode would write,
  and `node_modules -> /opt/opencode-config/node_modules`. lux fills a fresh
  home volume from the image's `/home/agent`, so a new Run starts with them
  and OpenCode installs nothing. The directory stays writable, so OpenCode
  still writes its own config there, and `OPENCODE_CONFIG_CONTENT`, agents and
  modes load as before. A home restored from before this image keeps whatever
  it has.
- To add your own plugin dependencies, replace the symlink with a directory
  (`rm ~/.config/opencode/node_modules`); OpenCode then installs into it as
  upstream does.

**When bumping `OPENCODE_VERSION`**, regenerate the lockfile:

```sh
cd images/default/opencode-config
printf '{\n  "dependencies": {\n    "@opencode-ai/plugin": "<version>"\n  }\n}\n' > package.json
rm package-lock.json && npm install --package-lock-only --ignore-scripts --save-exact
```

and check that OpenCode's install condition (`packages/core/src/npm.ts`,
`install`) has not changed; the smoke test fails if OpenCode starts the
install in a seeded home.

## Credentials and network

The image holds no credentials or agent configuration. Pass keys as profile
`secrets`, for example:

```toml
[profiles.default]
image = "ghcr.io/marcioapm/luxmux:latest"
secrets = ["ANTHROPIC_API_KEY", "OPENAI_API_KEY"]
egress = ["api.anthropic.com", "api.openai.com", "github.com", "api.github.com"]
```

lux denies egress by default, so list the hosts each agent needs.

The vendors' documented switches for update checks and telemetry are set,
and a profile's `env` can override any of them:

| Agent | Setting |
| --- | --- |
| Claude Code | `DISABLE_AUTOUPDATER=1`, `DISABLE_TELEMETRY=1`, `DISABLE_ERROR_REPORTING=1` |
| OpenCode 1 and 2 | `OPENCODE_DISABLE_AUTOUPDATE=true` |
| Antigravity | `AGY_CLI_DISABLE_AUTO_UPDATE=1` (undocumented; with it, agy 1.6.4 no longer contacts its update server) |
| Codex | `/etc/codex/config.toml` (the system layer): `check_for_update_on_startup = false`, `analytics.enabled = false`, `feedback.enabled = false` |

## Tags and publishing

`.github/workflows/image.yml` builds each architecture on a native runner and
merges them into one manifest with provenance and SBOM attestations:

- a `vX.Y.Z` tag pushes `:X.Y.Z` (`v0.2.0` → `:0.2.0`), and moves `:latest`
  only if it is the highest `vX.Y.Z` tag in the repository, so `:latest`
  never moves backwards;
- a pre-release tag (`v0.3.0-rc.1`) pushes `:0.3.0-rc.1` and leaves `:latest`;
- `workflow_dispatch` on a tag rebuilds that tag's image, and moves `:latest`
  only when run with `latest = true` (and the tag is the highest release); on
  a branch it builds and smoke-tests without pushing;
- every push to `main`, and every pull request touching `images/**` or the
  workflow, builds and smoke-tests both architectures without pushing, so a
  broken image shows up before a release is tagged.

A luxmux release binary defaults to the image of its own version, and
`luxmux config init` writes that tag; a development, pseudo-version or
pre-release build uses `:latest` for both.

**A release's image exists only once its workflow run is green.** The tag
publishes the luxmux module and starts the image build at the same moment,
so for the length of that run (and for good if it fails) a release binary
names an image that cannot be pulled yet. luxmux cannot detect a failed
pull and does not fall back by itself: set the image by hand, e.g.
`image = "ghcr.io/marcioapm/luxmux:latest"` in the profile. Maintainers:
push the tag, wait for "Default image" to succeed on it, and only then
announce the release.

**The first push creates a private package.** The owner must make it public
once, on GitHub: the package's **Package settings → Change visibility →
Public**. Until then the image cannot be pulled anonymously; set
`image = "ubuntu:26.04"` in the profile (the light alternative `luxmux config
init` documents), which has no agents or extra tools.

## Updating

Bump the `ARG`s in the Dockerfile:

- `UBUNTU_DIGEST`: `docker buildx imagetools inspect ubuntu:26.04`, the index
  digest at the top.
- `NODE_VERSION` and its hashes: the newest `v26.x` in
  `https://nodejs.org/dist/index.json`, hashes from its `SHASUMS256.txt`.
- `UV_VERSION` and its hashes: the release's `*.tar.gz.sha256` assets.
- `CLAUDE_CODE_VERSION`, `OPENCODE_VERSION`, `CODEX_VERSION`:
  `npm view <package> version`. An `OPENCODE_VERSION` bump also regenerates
  `opencode-config/` (see "OpenCode's plugin dependencies").
- `OPENCODE2_VERSION`: `npm view @opencode/cli version`.
- `AGY_RELEASE` and its hashes: the `url` and `sha512` in the manifests named
  in the Dockerfile.
- `EDGE_TTS_VERSION`: `info.version` in `https://pypi.org/pypi/edge-tts/json`.
- `GH_KEYRING_SHA256` only when GitHub rotates its apt key.

## Building and testing locally

```sh
docker buildx build --platform linux/amd64 --load -t luxmux-image:amd64 images/default
docker run --rm --network none \
  --tmpfs /home/agent:uid=1000,gid=1000,mode=0700 \
  -v "$PWD/images/default/smoke.sh:/smoke.sh:ro" \
  luxmux-image:amd64 sh /smoke.sh
docker run --rm --network none -e SMOKE_IMAGE_HOME=1 \
  -v "$PWD/images/default/smoke.sh:/smoke.sh:ro" \
  luxmux-image:amd64 sh /smoke.sh
```

The second run keeps the image's own `/home/agent`, which lux seeds a new
Run's home volume from.

The smoke test runs as the image's `USER`, as lux does (so no `--user`),
with an empty home, no network and no credentials. It checks that:

- the user is `agent` (uid 1000) and `HOME` is a writable `/home/agent`, the
  path luxmux's home volume is mounted at;
- every agent and tool starts (the CLIs must also print a version),
  `opencode` is 1.x and `opencode2` 2.x, and the login shell's Node is 26.x;
- no build step left a root-owned directory in `/tmp`;
- ffmpeg has `libx264` and the `drawtext`, `subtitles`, `ass` and `overlay`
  filters, and a one-second drawtext render to H.264 decodes to 25 frames;
- an espeak-ng WAV is PCM and lasts at least 0.5 s;
- a Python venv can be created and the login shell's locale loads;
- OpenCode does not install its plugin dependencies: in a home copied from
  `/etc/skel`, `opencode debug config` (with a throwaway no-op plugin, so it
  awaits the install) exits 0, starts no install and writes nothing under
  `/opt/opencode-config`, whose `@opencode-ai/plugin` must be OpenCode's own
  version; as a control, an empty home must start the install;
- with `SMOKE_IMAGE_HOME=1` (no empty home mounted), the image's
  `/home/agent/.config/opencode` is owned by and writable for uid 1000, holds
  the same seed, and OpenCode in a copy of that home installs nothing either.

Each failing check prints `smoke: FAIL:` and what failed. For `linux/arm64`
on an amd64 machine, the same commands work with QEMU binfmt installed.

Size at the versions above, measured as gzip of `docker save` (close to the
registry's compressed layers): amd64 about 1.2 GB (3.1 GB unpacked). Most of
it is the five agents' native binaries (agy alone is about 377 MB unpacked,
OpenCode 2 about 271 MB) and the ffmpeg package's
hard dependencies, which include SDL, Mesa and LLVM (about 180 MB unpacked
for `libllvm21` and `mesa-libgallium`).
