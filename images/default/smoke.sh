#!/bin/sh
# The default image's smoke test. Run it as lux would: as the image's USER
# (no --user), with an empty home, no network and no credentials. Every
# failed check names itself on stderr and exits 1.
set -u

fail() {
	echo "smoke: FAIL: $*" >&2
	exit 1
}

run() {
	"$@" >/dev/null 2>&1 || fail "'$*' exited non-zero"
	echo "ok: $*"
}

# One ffprobe field list as a CSV line, without the section prefix.
ffprobe_csv() {
	ffprobe -v error -of csv=p=0 "$@" 2>/dev/null
}

out='' seed='' oc='' ctl=''
trap 'rm -rf "$out" "$seed" "$oc" "$ctl"' 0

# Whether the image's own /home/agent is visible (no empty home mounted over it),
# recorded before anything runs opencode: opencode --version creates
# ~/.config/opencode, so a later test would see it in an empty home too.
image_home=no
[ -e /home/agent/.config/opencode ] && image_home=yes
# Run without an empty home over /home/agent, SMOKE_IMAGE_HOME=1 requires the image's
# own home, which lux seeds a new Run's home volume from. Copied now, before any
# command below starts opencode in it, for the cold-start check further down.
if [ "${SMOKE_IMAGE_HOME:-0}" = 1 ]; then
	[ "$image_home" = yes ] || fail "SMOKE_IMAGE_HOME=1 but the image's /home/agent has no .config/opencode"
	seed=$(mktemp -d) || fail "mktemp -d failed"
	cp -a /home/agent/. "$seed/" || fail "copying the image's /home/agent failed"
fi

# The workload user and the home luxmux's home volume is mounted at.
[ "$(id -un)" = agent ] || fail "workload user is $(id -un), want agent"
[ "$(id -u)" = 1000 ] || fail "workload uid is $(id -u), want 1000"
[ "${HOME:-}" = /home/agent ] || fail "HOME is '${HOME:-}', want /home/agent"
probe="$HOME/.smoke-write.$$"
# A subshell: a failed redirection on a special builtin would exit this shell.
(: >"$probe") 2>/dev/null || fail "HOME $HOME is not writable by $(id -un)"
rm -f "$probe"

for tool in claude opencode codex git gh node uv rg fd espeak-ng edge-tts; do
	v=$("$tool" --version 2>/dev/null) || fail "'$tool --version' exited non-zero"
	[ -n "$v" ] || fail "'$tool --version' printed nothing"
	echo "ok: $tool --version"
done
# The coder image runs this test on a base released before these two; it sets
# SMOKE_OLD_BASE=1 until its BASE_IMAGE has them.
new_agents='opencode2 agy'
[ "${SMOKE_OLD_BASE:-0}" = 1 ] && new_agents=''
for tool in $new_agents; do
	v=$("$tool" --version 2>/dev/null) || fail "'$tool --version' exited non-zero"
	[ -n "$v" ] || fail "'$tool --version' printed nothing"
	echo "ok: $tool --version"
done
# Both OpenCode packages have an `opencode` bin: opencode must stay 1.x.
case "$(opencode --version 2>/dev/null)" in
1.*) echo "ok: opencode is 1.x" ;;
*) fail "opencode is '$(opencode --version 2>/dev/null)', want 1.x" ;;
esac
if [ -n "$new_agents" ]; then
	case "$(opencode2 --version 2>/dev/null)" in
	*v2.*) echo "ok: opencode2 is 2.x" ;;
	*) fail "opencode2 is '$(opencode2 --version 2>/dev/null)', want 2.x" ;;
	esac
fi
# OpenCode's scratch directory: one left by a root build step would be unwritable.
[ -w /tmp/opencode ] || fail "/tmp/opencode is not writable by $(id -un)"
echo "ok: /tmp/opencode is writable"
run ffprobe -version
run bash -lc true

v=$(bash -lc 'node --version' 2>/dev/null) || fail "login 'node --version' exited non-zero"
case "$v" in
v26.*) echo "ok: node is $v" ;;
*) fail "node is '$v', want v26.x" ;;
esac

encoders=$(ffmpeg -hide_banner -encoders 2>/dev/null) || fail "'ffmpeg -encoders' exited non-zero"
echo "$encoders" | grep -qw libx264 || fail "ffmpeg has no libx264 encoder"
echo "ok: ffmpeg encoder libx264"
filters=$(ffmpeg -hide_banner -filters 2>/dev/null) || fail "'ffmpeg -filters' exited non-zero"
for f in drawtext subtitles ass overlay; do
	echo "$filters" | grep -qE "^ [^ ]+ $f " || fail "ffmpeg has no $f filter"
	echo "ok: ffmpeg filter $f"
done

# Renders, offline: drawtext needs a font from fontconfig, libx264 must encode.
out=$(mktemp -d) || fail "mktemp -d failed"
ffmpeg -hide_banner -nostdin -f lavfi -i color=c=black:s=320x240:r=25:d=1 \
	-vf drawtext=text=ok:fontcolor=white -c:v libx264 "$out/x.mp4" >/dev/null 2>&1 ||
	fail "drawtext/libx264 render exited non-zero"
echo "ok: drawtext/libx264 render"
stream=$(ffprobe_csv -select_streams v:0 -show_entries stream=codec_name,width,height "$out/x.mp4") ||
	fail "ffprobe cannot read the rendered mp4"
[ "$stream" = h264,320,240 ] || fail "rendered mp4 stream is '$stream', want h264,320,240"
echo "ok: rendered mp4 is $stream"
ffmpeg -v error -xerror -nostdin -i "$out/x.mp4" -f framemd5 "$out/frames.md5" >/dev/null 2>&1 ||
	fail "the rendered mp4 does not decode"
frames=$(grep -c '^0,' "$out/frames.md5") || fail "the rendered mp4 has no decoded frames"
[ "$frames" = 25 ] || fail "the rendered mp4 decodes to $frames frames, want 25"
echo "ok: rendered mp4 decodes to $frames frames"

espeak-ng -w "$out/x.wav" "smoke test" >/dev/null 2>&1 || fail "espeak-ng render exited non-zero"
echo "ok: espeak-ng render"
codec=$(ffprobe_csv -select_streams a:0 -show_entries stream=codec_name "$out/x.wav") ||
	fail "ffprobe cannot read the espeak-ng wav"
case "$codec" in
pcm_*) echo "ok: espeak-ng wav is $codec" ;;
*) fail "espeak-ng wav codec is '$codec', want pcm_*" ;;
esac
dur=$(ffprobe_csv -show_entries format=duration "$out/x.wav") ||
	fail "ffprobe cannot read the espeak-ng wav duration"
awk -v duration="$dur" 'BEGIN {
	exit !(duration ~ /^[0-9]+([.][0-9]+)?$/ && duration + 0 >= 0.5)
}' || fail "espeak-ng wav lasts '$dur' s, want >= 0.5 s"
echo "ok: espeak-ng wav duration >= 0.5s"

python3 -m venv "$out/venv" >/dev/null 2>&1 || fail "python3 -m venv failed"
echo "ok: python3 -m venv"
locale_errors=$(bash -lc locale 2>&1 >/dev/null) || fail "login locale exited non-zero"
[ -z "$locale_errors" ] || fail "the login shell's locale is not available"
echo "ok: login locale"

# luxmux starts `bash -l`: the agents must stay on its PATH.
for a in claude opencode codex $new_agents ffmpeg edge-tts; do
	bash -lc "command -v $a" >/dev/null 2>&1 || fail "$a is not on the login shell's PATH"
done

# Package-manager caches must stay out of the persisted home, login shell included.
# shellcheck disable=SC2016 # expanded by the login shell, not here
for c in 'npm config get cache' 'uv cache dir' 'echo $XDG_CACHE_HOME'; do
	d=$(bash -lc "$c" 2>/dev/null) || fail "'$c' exited non-zero"
	case "$d" in
	"$HOME" | "$HOME"/* | '') fail "'$c' is '$d', want a path outside $HOME" ;;
	esac
done
npm cache verify >/dev/null 2>&1 || fail "npm cache $(npm config get cache) is not usable by $(id -un)"
[ ! -e "$HOME/.npm" ] && [ ! -e "$HOME/.cache" ] || fail "a cache directory was created under $HOME"

# OpenCode must not install its plugin dependencies at start (README.md, "OpenCode's
# plugin dependencies"). Because OpenCode starts the install in a detached fiber,
# oc_install_started drops a throwaway no-op plugin into HOME so bootstrap awaits
# the install before exiting (Config.waitForDependencies, OpenCode 1.19.6). An empty
# home acts as a control and must start the install (failing offline), or the check
# is blind. OC_STATUS records opencode's exit status.
oc_install_started() {
	mkdir -p "$1/.config/opencode/plugins" || fail "creating plugins dir in $1 failed"
	echo 'export default async () => ({})' >"$1/.config/opencode/plugins/smoke-noop.js" ||
		fail "writing the no-op plugin into $1 failed"
	(cd "$1" && env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u XDG_DATA_HOME -u XDG_CACHE_HOME HOME="$1" \
		NPM_CONFIG_FETCH_RETRIES=0 NPM_CONFIG_FETCH_TIMEOUT=10000 \
		timeout 60 opencode debug config --print-logs --log-level INFO >"$1/oc.out" 2>"$1/oc.log")
	OC_STATUS=$?
	rm -f "$1/.config/opencode/plugins/smoke-noop.js"
	rmdir "$1/.config/opencode/plugins" 2>/dev/null
	# The lock is $XDG_STATE_HOME/opencode/locks/sha1("npm-install:<dir>").lock, removed on
	# release; offline the install fails and logs "background dependency install failed".
	k=$(printf 'npm-install:%s' "$1/.config/opencode" | sha1sum | cut -d' ' -f1)
	[ -e "$1/.local/state/opencode/locks/$k.lock" ] || grep -q 'dependency install' "$1/oc.log"
}
check_opencode_seed() {
	seed_dir=$1 label=${2:-$1}
	[ "$(readlink "$seed_dir/node_modules")" = /opt/opencode-config/node_modules ] ||
		fail "$label/node_modules is not a symlink to /opt/opencode-config/node_modules"
	for f in package.json package-lock.json; do
		cmp -s "$seed_dir/$f" "/opt/opencode-config/$f" ||
			fail "$label/$f differs from /opt/opencode-config's"
	done
}
check_opencode_no_install() {
	if oc_install_started "$1"; then
		fail "OpenCode started its plugin dependency install in $2: $(grep -m1 'dependency install' "$1/oc.log")"
	fi
	[ "$OC_STATUS" = 0 ] || fail "opencode debug config in $2 exited $OC_STATUS: $(tail -n 3 "$1/oc.log")"
}
oc=$(mktemp -d) || fail "mktemp -d failed"
cp -a /etc/skel/. "$oc/" || fail "copying /etc/skel to a fresh home failed"
c=$oc/.config/opencode
check_opencode_seed "$c" /etc/skel/.config/opencode
v=$(opencode --version 2>/dev/null)
p=$(jq -r .version /opt/opencode-config/node_modules/@opencode-ai/plugin/package.json 2>/dev/null)
[ "$p" = "$v" ] || fail "/opt/opencode-config has @opencode-ai/plugin '$p', want opencode's version '$v'"
[ ! -w /opt/opencode-config/node_modules ] || fail "/opt/opencode-config/node_modules is writable by $(id -un)"
# The image's own home, where lux seeds from; hidden when the smoke test mounts an empty home.
if [ "$image_home" = yes ]; then
	for d in /home/agent/.config /home/agent/.config/opencode; do
		[ "$(stat -c %u:%g "$d")" = 1000:1000 ] || fail "$d is owned by $(stat -c %u:%g "$d"), want 1000:1000"
	done
	(: >/home/agent/.config/opencode/.smoke-write) 2>/dev/null ||
		fail "/home/agent/.config/opencode is not writable by $(id -un)"
	rm -f /home/agent/.config/opencode/.smoke-write
	check_opencode_seed /home/agent/.config/opencode
	echo "ok: the image's /home/agent/.config/opencode is seeded"
fi
if [ "${SMOKE_IMAGE_HOME:-0}" = 1 ]; then
	check_opencode_no_install "$seed" "a copy of the image's /home/agent"
	echo "ok: opencode starts in a copy of the image's /home/agent without installing its plugin dependencies"
fi
check_opencode_no_install "$oc" "a seeded home"
[ -L "$c/node_modules" ] || fail "OpenCode replaced ~/.config/opencode/node_modules"
w=$(find /opt/opencode-config -newer "$c/package.json" 2>/dev/null | head -n 1)
[ -z "$w" ] || fail "OpenCode wrote under /opt/opencode-config ($w)"
echo "ok: opencode starts in a seeded home without installing its plugin dependencies"
ctl=$(mktemp -d) || fail "mktemp -d failed"
oc_install_started "$ctl" || fail "control: OpenCode in an empty home took no npm-install lock (the check above is blind)"
echo "ok: control: opencode in an empty home starts the install"
echo "smoke: PASS"
