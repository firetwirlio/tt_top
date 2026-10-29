#!/usr/bin/env bash
# Verify the local environment against env/versions.txt.
#
#   scripts/check_env.sh                 host basics + pinned container image (everyone)
#   scripts/check_env.sh --build-server  also Vivado, AMD plugin, MCP server (Blake's PC)
#   scripts/check_env.sh --container     inside the iic-osic-tools container: EDA tools on PATH
#
# Prints one PASS/FAIL line per check and exits 1 if any check failed.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSIONS="$ROOT/env/versions.txt"
MODE="${1:-host}"
FAILS=0

pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; FAILS=$((FAILS + 1)); }

pin() {
    local v
    v="$(grep -E "^$1=" "$VERSIONS" | head -1 | cut -d= -f2-)"
    [ -n "$v" ] || { echo "check_env: $1 missing from $VERSIONS" >&2; exit 2; }
    printf '%s' "$v"
}

need_cmd() {
    if command -v "$1" >/dev/null 2>&1; then pass "$1 on PATH"; else fail "$1 not on PATH"; fi
}

check_host() {
    need_cmd git
    need_cmd make
    need_cmd python3
    if python3 -c 'import yaml' 2>/dev/null; then pass "python3 yaml module"; else fail "python3 yaml module (pip install pyyaml)"; fi

    local image from
    image="$(pin IIC_OSIC_TOOLS_IMAGE)"
    from="$(grep -E '^FROM ' "$ROOT/env/Dockerfile" | head -1 | awk '{print $2}')"
    if [ "$from" = "$image" ]; then pass "env/Dockerfile FROM matches $image"; else fail "env/Dockerfile FROM is '$from', versions.txt pins '$image'"; fi

    if ! command -v docker >/dev/null 2>&1; then
        fail "docker not on PATH"
    elif docker image inspect "$image" >/dev/null 2>&1; then
        pass "docker image $image pulled"
    else
        fail "docker image $image not pulled (docker pull $image)"
    fi

    if [ "$(git -C "$ROOT" config core.hooksPath)" = ".githooks" ]; then pass "git hooks wired (.githooks)"; else fail "git hooks not wired (run scripts/setup.sh)"; fi
}

check_build_server() {
    local want got
    want="$(pin VIVADO_VERSION)"
    if command -v vivado >/dev/null 2>&1; then
        got="$(vivado -version 2>/dev/null | grep -oE 'v[0-9]{4}\.[0-9]+(\.[0-9]+)?' | head -1 | tr -d v)"
        if [ "$got" = "$want" ]; then pass "Vivado $got"; else fail "Vivado is '$got', pinned $want"; fi
    else
        fail "vivado not on PATH"
    fi

    local plugin
    plugin="$(pin AMD_PLUGIN)"
    want="$(pin AMD_PLUGIN_VERSION)"
    got="$(python3 - "$plugin" <<'EOF'
import json, os, sys
path = os.path.expanduser("~/.claude/plugins/installed_plugins.json")
try:
    data = json.load(open(path))
except OSError:
    sys.exit(0)
for key, entries in data.get("plugins", {}).items():
    if key.split("@")[0] == sys.argv[1]:
        for e in entries if isinstance(entries, list) else [entries]:
            print(e.get("version", ""))
            sys.exit(0)
EOF
)"
    if [ "$got" = "$want" ]; then pass "AMD plugin $plugin $got"; else fail "AMD plugin $plugin is '${got:-not installed}', pinned $want"; fi

    # MCP server binary: $VIVADO_MCP_SERVER, else the command registered in ~/.claude.json.
    local server="${VIVADO_MCP_SERVER:-}"
    if [ -z "$server" ]; then
        server="$(python3 - <<'EOF'
import json, os
def find(o):
    if isinstance(o, dict):
        if "vivado-mcp" in o and isinstance(o["vivado-mcp"], dict):
            return o["vivado-mcp"].get("command", "")
        for v in o.values():
            r = find(v)
            if r:
                return r
    return ""
try:
    print(find(json.load(open(os.path.expanduser("~/.claude.json")))))
except OSError:
    pass
EOF
)"
    fi
    want="$(pin AMD_MCP_SERVER_VERSION)"
    if [ -n "$server" ] && [ -x "$server" ]; then
        got="$("$server" --version 2>/dev/null | grep -oE 'vivado-mcp-server [0-9.]+' | awk '{print $2}')"
        if [ "$got" = "$want" ]; then pass "vivado-mcp-server $got"; else fail "vivado-mcp-server is '$got', pinned $want"; fi
    else
        fail "vivado-mcp-server not found (register it in Claude Code or set VIVADO_MCP_SERVER)"
    fi
}

check_container() {
    local t
    for t in magic klayout netgen ngspice xschem ghdl yosys iverilog verilator openroad; do
        need_cmd "$t"
    done
    local pdk
    pdk="$(pin PDK)"
    if [ "${PDK:-}" != "$pdk" ]; then
        fail "PDK is '${PDK:-unset}', pinned $pdk (the image defaults to another PDK; pass -e PDK=$pdk)"
    elif [ -n "${PDK_ROOT:-}" ] && [ -d "$PDK_ROOT/$pdk" ]; then
        pass "PDK $pdk at $PDK_ROOT/$pdk"
    else
        fail "PDK_ROOT not set or $pdk missing under it"
    fi
}

case "$MODE" in
    host)           check_host ;;
    --build-server) check_host; check_build_server ;;
    --container)    check_container ;;
    *) echo "usage: $0 [--build-server|--container]" >&2; exit 2 ;;
esac

if [ "$FAILS" -gt 0 ]; then
    echo "check_env: $FAILS check(s) failed"
    exit 1
fi
echo "check_env: all checks passed"
