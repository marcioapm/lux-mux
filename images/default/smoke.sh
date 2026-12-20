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
trap 'for d in "$out" "$seed" "$oc" "$ctl"; do [ -n "$d" ] && rm -rf "$d"; done' 0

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
for a in claude opencode codex ffmpeg edge-tts; do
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
# plugin dependencies"). A fresh home as lux seeds it (from the image's /home/agent,
# the same files as /etc/skel): starting OpenCode there must take no npm-install lock
# and write nothing into the read-only tree. The control, an empty home, must take
# the lock (no network here, so that install fails), or this check proves nothing.
# OpenCode starts that install in a detached fiber and a command may exit before
# it takes the lock, so the check gives the throwaway home a no-op local plugin
# (never in the image): with a plugin, OpenCode's bootstrap awaits the install
# before it loads plugins (Config.waitForDependencies, OpenCode 1.19.3), so the
# install has run, or failed offline, before opencode exits.
# oc_install_started HOME: OpenCode's bootstrap in HOME, then whether it started the
# install; OC_STATUS is opencode's exit status.
oc_install_started() {
	mkdir -p "$1/.config/opencode/plugins" &&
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
oc=$(mktemp -d) || fail "mktemp -d failed"
cp -a /etc/skel/. "$oc/" || fail "copying /etc/skel to a fresh home failed"
c=$oc/.config/opencode
[ "$(readlink "$c/node_modules")" = /opt/opencode-config/node_modules ] ||
	fail "/etc/skel/.config/opencode/node_modules is not a symlink to /opt/opencode-config/node_modules"
cmp -s "$c/package-lock.json" /opt/opencode-config/package-lock.json ||
	fail "/etc/skel/.config/opencode/package-lock.json differs from /opt/opencode-config's"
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
	[ "$(readlink /home/agent/.config/opencode/node_modules)" = /opt/opencode-config/node_modules ] ||
		fail "/home/agent/.config/opencode/node_modules is not a symlink to /opt/opencode-config/node_modules"
	for f in package.json package-lock.json; do
		cmp -s "/home/agent/.config/opencode/$f" "/opt/opencode-config/$f" ||
			fail "/home/agent/.config/opencode/$f differs from /opt/opencode-config's"
	done
	echo "ok: the image's /home/agent/.config/opencode is seeded"
fi
if [ "${SMOKE_IMAGE_HOME:-0}" = 1 ]; then
	if oc_install_started "$seed"; then
		fail "OpenCode started its plugin dependency install in a copy of the image's /home/agent: $(grep -m1 'dependency install' "$seed/oc.log")"
	fi
	[ "$OC_STATUS" = 0 ] || fail "opencode debug config in a copy of the image's /home/agent exited $OC_STATUS: $(tail -n 3 "$seed/oc.log")"
	echo "ok: opencode starts in a copy of the image's /home/agent without installing its plugin dependencies"
fi
if oc_install_started "$oc"; then
	fail "OpenCode started its plugin dependency install in a seeded home: $(grep -m1 'dependency install' "$oc/oc.log")"
fi
[ "$OC_STATUS" = 0 ] || fail "opencode debug config in a seeded home exited $OC_STATUS: $(tail -n 3 "$oc/oc.log")"
[ -L "$c/node_modules" ] || fail "OpenCode replaced ~/.config/opencode/node_modules"
w=$(find /opt/opencode-config -newer "$c/package.json" 2>/dev/null | head -n 1)
[ -z "$w" ] || fail "OpenCode wrote under /opt/opencode-config ($w)"
echo "ok: opencode starts in a seeded home without installing its plugin dependencies"
ctl=$(mktemp -d) || fail "mktemp -d failed"
oc_install_started "$ctl" || fail "control: OpenCode in an empty home took no npm-install lock (the check above is blind)"
echo "ok: control: opencode in an empty home starts the install"
echo "smoke: PASS"
