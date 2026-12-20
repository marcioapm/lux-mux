# The coder image

`ghcr.io/marcioapm/luxmux:coder` is the [default image](../default/README.md)
plus the toolchains coding agents build and test with. It is built `FROM`
the default image pinned by digest, so it has everything that one has (the
three agents, Node, Python/uv, gh, ffmpeg, …) and luxmux treats it the same
way: it is the `ghcr.io/marcioapm/luxmux` repository, so its Runs get the
`/home/agent` state volume.

| | |
| --- | --- |
| Base | `ghcr.io/marcioapm/luxmux:0.4.0`, pinned by digest (`BASE_IMAGE`) |
| Go | `1.27.3` from go.dev, in `/usr/local/go`; `GOTOOLCHAIN=local` |
| Java | OpenJDK `25` (Ubuntu's `openjdk-25-jdk-headless`); Gradle comes from each repository's wrapper |
| Rust | rustup `1.29.1` in `/opt/cargo`, default toolchain `1.99.1`, plus `1.94.0` preinstalled (`RUST_EXTRA_TOOLCHAINS`), each with rustfmt and clippy |
| C/C++ | Clang/LLVM `23` from apt.llvm.org: clang, clang++, lld, llvm tools, clang-format, clang-tidy, clangd, libc++; unversioned names in `/usr/local/bin`. `cc`/`c++` stay GCC. cmake, ninja, libssl-dev |
| Gate | `diff-guard` in `/usr/local/bin` |
| Bun | `1.4.2` from the GitHub release, root-owned in `/usr/local/bin` (`bunx` → `bun`); `BUN_INSTALL` and its cache under `/tmp/agent-cache` |
| Browsers | the system libraries Playwright's Chromium needs (see "Browsers"); no browser |
| Containers | rootless Podman `5.7` (Ubuntu's), `docker` → podman (`podman-docker`), `docker compose` / `podman compose` → `podman-compose` `1.5`; crun, conmon, catatonit (`--init`), netavark, aardvark-dns, nftables, passt/pasta, slirp4netns, fuse-overlayfs, uidmap; short names resolve to `docker.io` |
| CLI tools | `psql`/`pg_isready` (postgresql-client), `redis-cli`, `sqlite3`, `socat`, `nc` (OpenBSD), `dig` (bind9-dnsutils), `file`, `tree`, `rsync`, `shellcheck`, `yq` (the jq wrapper) |

Every independently downloaded archive is checked against a sha256 pinned in
the [Dockerfile](Dockerfile); the LLVM apt key is checked too. Tool and
toolchain versions are build `ARG`s there, with the corresponding smoke-test
expectations in `smoke.sh`.

## How it fits lux

- **Caches stay out of the home**, as in the default image: `GOPATH`,
  `GOMODCACHE`, `CARGO_HOME` and `GRADLE_USER_HOME` are under
  `/tmp/agent-cache`, the container's writable layer, discarded on stop. A
  stop never exports module caches or build outputs with the home volume.
  Seed them with lux cache volumes instead.
- **Rust toolchains.** `RUSTUP_HOME=/opt/rustup` is owned by `agent`, so a
  repository whose `rust-toolchain.toml` pins a toolchain that is not
  preinstalled still gets it (downloaded into the container layer, gone on
  stop; static.rust-lang.org must be in the Run's egress). Preinstall the
  ones you use through `RUST_EXTRA_TOOLCHAINS` so a Run needs no download.
  Cargo's binaries (`cargo`, `rustc`, `rustup`) are in `/opt/cargo/bin`; a
  `cargo install` goes to `$CARGO_HOME/bin`, which is not on `PATH`.
- **Go** never downloads a newer toolchain on its own (`GOTOOLCHAIN=local`):
  a module whose `go` line is newer than the image's fails loudly instead.
- **Bun** is a single root-owned binary, like Go and Node. A `bun install -g`
  goes to `$BUN_INSTALL` under `/tmp/agent-cache`, not the home.

## Browsers

The image ships no browser, only the system libraries Playwright's Chromium
links: the base image's, plus `libatk1.0-0t64`, `libatk-bridge2.0-0t64`,
`libatspi2.0-0t64`, `libxcomposite1`, `libxdamage1` and `libcups2t64` from
Playwright's ubuntu26.04 table. A Run has no root, so `playwright install
--with-deps` cannot add them. `playwright install chromium` downloads Chrome
for Testing and its headless shell into `/tmp/agent-cache/ms-playwright`,
so the Run's egress needs `cdn.playwright.dev`, plus PyPI or npm for
Playwright itself. There is no Google Chrome (no arm64 Linux build), and
headed mode needs an X server, which the image lacks.

## Containers in a Run

The image has rootless Podman so an agent can run a repository's
database-backed tests and Docker e2e (`docker run`, `docker compose up`).
It works only in a Run with **`sandbox.nestedContainers: true`**, placed on a
host or EC2 pool that offers nested containers (lux `docs/runspec.md`,
"Nested containers"). Elsewhere `podman` is present but cannot start
containers.

- **`docker` is Podman**, through `podman-docker`'s `/usr/bin/docker` exec
  wrapper (its notice is silenced by `/etc/containers/nodocker`). There is no
  daemon and no socket; tools that speak the Docker API (testcontainers, for
  one) need a Podman API socket from `podman system service`, which the
  image does not start.
- **`docker compose` is podman-compose**, set as Podman's compose provider in
  `/etc/containers/containers.conf`. It drives the podman CLI, so it needs
  no socket either. Services resolve each other by name through
  aardvark-dns; `depends_on` orders starts but does not wait for health.
- **Short names resolve to Docker Hub**, as under Docker:
  `/etc/containers/registries.conf.d/50-docker-io.conf` makes `docker.io`
  the only search registry, so `docker run versity/versitygw:v1.7.0` pulls
  `docker.io/versity/versitygw:v1.7.0` without a prompt. The aliases in
  Podman's `shortnames.conf` (`alpine`, `ubuntu`, …) still apply first.
- **Storage.** lux mounts an ephemeral volume at
  `~/.local/share/containers`, where Podman's default store gets native
  kernel overlay. Nothing configures another graphroot or a
  `mount_program`: off that volume (the container's own overlay root),
  Podman falls back to fuse-overlayfs by itself. Images and containers are
  gone at each placement; they are never in the home snapshot.
- **No `XDG_RUNTIME_DIR` needed.** Without one, Podman keeps its runtime
  state in `/tmp/storage-run-1000`, which is fresh in every placement.
- **pasta is a hard link to passt**, `pasta.avx2` to `passt.avx2` (x86_64),
  made after the image's last apt step. AppArmor attaches profiles by exec
  path: through Ubuntu's `pasta -> passt` symlink a host's `passt` profile
  applies and every inner container fails with "Couldn't open network
  namespace … Permission denied" (lux#115). An apt install or upgrade of
  passt in a later layer restores the symlink; redo the links after it.
- **Subordinate ids inside 0–65535**: `agent:1:999` and `agent:1001:64535` in
  `/etc/subuid` and `/etc/subgid`. A Run maps only container ids 0–65535, so
  `useradd`'s default `agent:100000:65536` cannot be mapped.
- **No setuid or setgid files.** A nested Run has no `no-new-privileges`, so
  any setuid program (`su`, `passwd`, `mount`) would make the agent root in
  its container. The build strips every setuid/setgid bit and fails if one
  remains; `newuidmap`/`newgidmap` get `cap_setuid`/`cap_setgid` as file
  capabilities instead, and the build fails if any other file has one.
  There is no sudo. Those two capabilities are safe only inside a user
  namespace, as every lux Run has: in the host's initial namespace they let
  `agent` act as host uids 1–65535. Outside lux, run the image with
  `--userns` (or under a rootless engine), or with
  `--security-opt no-new-privileges`, which also disables nested Podman.
- Inner containers have the Run's egress rules, and share its CPU and memory
  limits unless the Run also sets `sandbox.cgroupDelegation: true`.

## Updating

Bump the `ARG`s in the Dockerfile, then the matching `*_WANT` versions at the
top of `smoke.sh`. Each toolchain is its own layer, ordered apt (JDK, LLVM),
apt (Podman, CLI tools and browser libraries), Go, Rust, Bun, so a Go, Rust
or Bun bump never reruns apt, and a Bun bump reruns nothing else:

- `BASE_IMAGE`: the default image's new release, `docker buildx imagetools
  inspect ghcr.io/marcioapm/luxmux:<version>`, the index digest at the top.
- `GO_VERSION` and its hashes: `https://go.dev/dl/?mode=json`.
- `RUSTUP_VERSION`: `https://static.rust-lang.org/rustup/release-stable.toml`;
  hashes from `rustup/archive/<version>/<target>/rustup-init.sha256`.
- `RUST_VERSION`: `[pkg.rust] version` in
  `https://static.rust-lang.org/dist/channel-rust-stable.toml`.
- `LLVM_MAJOR`: the newest `llvm-toolchain-<codename>-<N>` at
  `https://apt.llvm.org/<codename>/dists/`. The packages are LLVM's own
  builds of the current point release.
- `JDK_MAJOR`: the current OpenJDK LTS in Ubuntu.
- `BUN_VERSION` and its hashes: the `bun-linux-x64.zip` and
  `bun-linux-aarch64.zip` lines of
  `https://github.com/oven-sh/bun/releases/download/bun-v<version>/SHASUMS256.txt`;
  `BUN_WANT` in `smoke.sh`.
- Podman, the CLI tools and the browser libraries are Ubuntu's, unpinned,
  and move when that layer rebuilds (a `BASE_IMAGE` bump or an edit to the
  step). Set `PODMAN_WANT` in `smoke.sh` to the new major.minor. Keep this
  step the image's last apt step: the pasta links and the setuid strip must
  come after every install. When Playwright is bumped, compare its
  `ubuntu26.04` Chromium dependency table with the libraries here and
  `CHROMIUM_SONAMES` in `smoke.sh`.
- `diff-guard.py`: copied from its source when it changes.
- `opencode-config/`: the default image's copy, used only while `BASE_IMAGE`
  predates OpenCode's preinstalled plugin dependencies (see below); keep it
  identical to `../default/opencode-config/`.

## OpenCode's plugin dependencies

OpenCode installs `@opencode-ai/plugin` into `~/.config/opencode` on every
start unless it is already there; in a fresh home that install stalled each
Run's start for minutes and sometimes ran to the memory limit (the default
image's [README](../default/README.md#opencodes-plugin-dependencies)). The
default image now preinstalls it in `/opt/opencode-config` and seeds
`~/.config/opencode` with a lockfile and a `node_modules` symlink. The coder
image's `BASE_IMAGE` (0.4.0) is older, so the Dockerfile repeats that step
after `diff-guard`, from its own `opencode-config/`; the step does nothing
when the base already has `/opt/opencode-config`. Remove it and
`opencode-config/` when `BASE_IMAGE` moves to a default release that has it.
The default smoke test (run first by `smoke.sh`) fails if OpenCode would
start the install in a fresh home.

## Tags and publishing

`.github/workflows/coder-image.yml` mirrors the default image's workflow,
with its own tags so the two images release independently:

- a `coder-vX.Y.Z` tag pushes `:coder-X.Y.Z`, and moves `:coder` only if it
  is the highest `coder-vX.Y.Z` tag;
- a pre-release tag (`coder-v0.3.0-rc.1`) pushes `:coder-0.3.0-rc.1` and
  leaves `:coder`;
- every push to `main` and every pull request touching `images/coder/**`,
  the default smoke test or the workflow builds and smoke-tests both
  architectures without pushing.

Current release: `coder-v0.3.0` (`:coder-0.3.0`). To release, tag
`coder-v0.3.0` on `main`; the `VERSION` build arg labels the image `0.3.0`
from the tag. The repository stays `ghcr.io/marcioapm/luxmux`, so luxmux
still recognises the image as its own (`IsDefaultImage`) and its Runs keep
the `/home/agent` volume. A release that adds a capability is a minor bump;
one that only moves pinned versions is a patch.

- `coder-0.3.0`: the system libraries headless Chromium needs (Playwright's
  own browser download now starts), podman short names resolve to
  `docker.io`, and Bun `1.4.2`.
- `coder-0.2.0`: rootless Podman, the docker shim, podman-compose and the
  CLI tools (`index sha256:7bdcfced86fda50db04e3430a4a5c2613c9af393c705a149aee069370d01e3c6`).
- `coder-0.1.0`: the default image plus Go, Java, Rust, Clang/LLVM and
  diff-guard.

## Building and testing locally

```sh
docker buildx build --platform linux/amd64 --load -t luxmux-coder:amd64 images/coder
docker run --rm --network none \
  --tmpfs /home/agent:uid=1000,gid=1000,mode=0700 \
  -v "$PWD/images/default/smoke.sh:/smoke-default.sh:ro" \
  -v "$PWD/images/coder/smoke.sh:/smoke.sh:ro" \
  luxmux-coder:amd64 sh /smoke.sh
docker run --rm --network none -e SMOKE_IMAGE_HOME=1 \
  -v "$PWD/images/default/smoke.sh:/smoke-default.sh:ro" \
  -v "$PWD/images/coder/smoke.sh:/smoke.sh:ro" \
  luxmux-coder:amd64 sh /smoke.sh
```

The second run keeps the image's own `/home/agent`, which lux seeds a new
Run's home volume from, and checks its OpenCode seed.

The smoke test runs the default image's smoke test first (which includes the
check that OpenCode does not install its plugin dependencies at start), then, offline: every
added tool is on the login shell's `PATH` and the LLVM tools, cmake and ninja
start; Go, Java, Clang and the default and extra Rust toolchains are the
pinned versions and `JAVA_HOME` holds a JDK; `bun` is the pinned version,
root-owned `0755`, with `bunx` → `bun`; the six sonames Chromium needs beyond
the base image are in `ldconfig -p` and load; a Go program, Bun JavaScript, a Java class, a
C++23 program (with libstdc++ and lld, and with libc++), and a Cargo project on
both the default and the pinned toolchain build and run; diff-guard flags a
source-inspection test and passes a clean tree; and no toolchain cache or store
lands in the home. For the engine it checks the Podman version, the `docker`
shim, the pasta hard links (same inode, not a symlink), the newuidmap and
newgidmap file capabilities and that no other file has one, that no setuid or
setgid file exists, and the exact subuid/subgid lines; every added CLI tool
runs (`sqlite3`, `yq` and `shellcheck` on a fixture, the rest print their
version). Where the container may create a user namespace it also runs
`podman info` as a Run starts it (no `XDG_RUNTIME_DIR`), checks that
`docker.io` is its only search registry, and runs `docker compose
version`; elsewhere it skips those, unless `SMOKE_ENGINE=1` requires them
(CI's second smoke step, which relaxes only seccomp and AppArmor). Every
command's exit status is checked before its output. A third CI step, with
network, installs Playwright 1.64.1's Chromium and renders a page headless.

### Nested proof

The smoke test starts no container. `nested-proof.sh` does, in a real nested
Run or in a stand-in with lux's nested flags (`internal/runner/nested.go`,
`placement.go`): rootful Podman, the image in rootful storage, and

```sh
sudo podman run --rm --user root \
  --userns=auto:size=65536 --cap-add=SYS_CHROOT \
  --device=/dev/fuse --device=/dev/net/tun \
  --security-opt=unmask=ALL --security-opt=label=disable \
  --security-opt=seccomp=<host profile with sethostname, setdomainname and setns allowed> \
  --security-opt=apparmor=unconfined \
  -v <fresh volume>:/home/agent/.local/share/containers \
  -v "$PWD/images/coder/nested-proof.sh:/nested-proof.sh:ro" \
  --entrypoint bash luxmux-coder:amd64 /nested-proof.sh
```

(`apparmor=unconfined` only where the host sets
`kernel.apparmor_restrict_unprivileged_userns=1`, as lux does.) It runs as
`agent`, with no `XDG_RUNTIME_DIR`. It requires the engine-store mount at
`~/.local/share/containers`, with Podman's graphroot on it, the overlay
driver, native overlay and no fuse-overlayfs. It then runs a container on
that store; a `docker run` on the default network that has a non-loopback
IPv4 address and a default route; Postgres published on `-p 55432:5432`,
checked with `pg_isready` and `psql -c 'select 1'`; and a two-service compose
file (Postgres and a client that reaches it as `db`, checks `select 40+2` is
42 and prints a per-run marker) under
`docker compose up --abort-on-container-exit`, which must exit 0 within 180 s
with the marker in the client's log. Every resource has a per-run name and is
removed (the compose project pinned with `-p`; Postgres data on a tmpfs, so no
anonymous volume is created, and none may be left) before it prints `NESTED PASS`. A failed cleanup is a failure.
`ALLOW_NO_STORE_MOUNT=1` runs the fallback demo instead: no mount, and
fuse-overlayfs is asserted. It ends in `FALLBACK DEMO PASS`, not
`NESTED PASS`. Images come from Docker Hub by digest, or from `/images.tar`,
which then needs `ALPINE_ID` and `PG_ID` (see its header), where the outer
container has no egress.

Size at `coder-0.2.0`, amd64: about 4.9 GB unpacked, 2.7 GB more than
the default image (mostly LLVM, the two Rust toolchains and the JDK; Podman
and the CLI tools are 175 MB of it). `coder-0.3.0` adds about 85 MB (arm64:
Bun 79 MB, the browser libraries 5 MB).
