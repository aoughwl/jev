#!/usr/bin/env bash
# Build the `jev` CLI (bin/jev), and with `test` the offline tests (and the
# opt-in live one), with aowlmony.
#
#   ./build.sh            builds bin/jev
#   ./build.sh test       also builds and runs tests/tjev (offline) and tests/tlive
#                         (skips unless JEV_LIVE=1 and TYPESAFE_API_KEY are set)
#   ./build.sh example    also builds bin/ask from examples/ask.aowl
#
# Deps are resolved by path (no package manager here), each a sibling checkout
# under $DEV (default ~/Desktop/dev) or the variable named:
#   jsonref   https://github.com/aoughwl/jsonref    ($JSONREF  or $DEV/jsonref)
#   requests  https://github.com/aoughwl/requests   ($AOWL_REQUESTS or $DEV/requests)
#   zlib      https://github.com/aoughwl/zlib       ($DEV/zlib)
#   tcp, net, tls (requests' native backend)        ($AOUGHWL_GIT or $DEV/aoughwl-git)
#
# NOTHING is built in place: this repo's sources are .aowl already, but some deps
# still ship .nim files, and `aowlmony build` renames .nim to .aowl in the folder
# it builds in, so every source (this repo's and the deps') is COPIED into build/
# first and any .nim there is renamed to .aowl. HTTP is requests' native backend
# (tcp -> net -> tls over the system OpenSSL 3); the curl-impersonate layer is
# compiled out with -d:requestsNoCurl.
# Builds run under ~/.local/bin/capped when it exists (CAP, default 3G).
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
DEV="${DEV:-$HOME/Desktop/dev}"
JSONREF="${JSONREF:-$DEV/jsonref}"
REQ="${AOWL_REQUESTS:-$DEV/requests}"
ZLIB="${ZLIB:-$DEV/zlib}"
GIT="${AOUGHWL_GIT:-$DEV/aoughwl-git}"
export TMPDIR="${TMPDIR:-/tmp}"
mkdir -p "$TMPDIR" bin

B="$ROOT/build"
rm -rf "$B"
mkdir -p "$B/deps"
for p in jsonref requests zlib; do
  case $p in jsonref) src="$JSONREF";; requests) src="$REQ";; zlib) src="$ZLIB";; esac
  mkdir -p "$B/deps/$p"; cp -r "$src/src" "$B/deps/$p/"
done
for p in tcp net tls; do
  mkdir -p "$B/deps/$p/src"
  for f in "$GIT/$p"/*.nim "$GIT/$p"/*.aowl; do if [ -e "$f" ]; then cp "$f" "$B/deps/$p/src/"; fi; done
  if [ -d "$GIT/$p/$p" ]; then cp -r "$GIT/$p/$p" "$B/deps/$p/src/"; fi
done
cp -r src tests examples "$B/"
find "$B" -name '*.nim' -exec sh -c 'mv "$1" "${1%.nim}.aowl"' _ {} \;

# A work-around for an aowlmony bug in the requests copy (not in jev itself): a proc
# returning `cstring` whose body is a string literal reaches gcc as a `string`
# assigned to `NC8*`. Return a module-level `let` instead.
python3 - "$B/deps/requests/src/requests/ffi.aowl" <<'EOF'
import sys
p = sys.argv[1]
s = open(p).read()
lit = '"libcurl-impersonate is not available in this build (Windows, or -d:requestsNoCurl)"'
old1 = "  proc curl_easy_strerror*(code: CURLcode): cstring = " + lit
old2 = "  proc curl_share_strerror*(code: CURLSHcode): cstring = " + lit
if old1 in s:
    s = s.replace(old1, "  let noCurlMsg: cstring = " + lit + "  # jev build copy: work-around\n"
                  "  proc curl_easy_strerror*(code: CURLcode): cstring = noCurlMsg")
    s = s.replace(old2, "  proc curl_share_strerror*(code: CURLSHcode): cstring = noCurlMsg")
open(p, "w").write(s)
EOF

P=("-p:$B/src")
for d in jsonref requests tcp net tls zlib; do P+=("-p:$B/deps/$d/src"); done
RUN=()
if [ -x "$HOME/.local/bin/capped" ]; then RUN=(env CAP="${CAP:-3G}" "$HOME/.local/bin/capped"); fi

build() {  # build SRC OUT: to a temporary name, then rename (a running binary is not overwritten)
  "${RUN[@]}" aowlmony build "$1" -o "$2.new" -d:requestsNoCurl "${P[@]}"
  mv -f "$2.new" "$2"
}

build "$B/src/jevcli.aowl" bin/jev
echo "built $ROOT/bin/jev"

case "${1:-}" in
  test)
    build "$B/tests/tjev.aowl" "$B/tjev"
    build "$B/tests/tlive.aowl" "$B/tlive"
    "${RUN[@]}" "$B/tjev"
    "${RUN[@]}" "$B/tlive"
    ;;
  example)
    build "$B/examples/ask.aowl" bin/ask
    echo "built $ROOT/bin/ask"
    ;;
esac
