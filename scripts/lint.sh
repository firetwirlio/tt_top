#!/usr/bin/env bash
# Lint everything that exists: VHDL (GHDL analyze, VHDL-2008), SystemVerilog (xvlog parse),
# Python (compile), shell (bash -n, shellcheck if installed), Tcl (tclsh parse if installed).
# Skips tt/ and ip/ (not ours). Exits 1 on the first category with errors, after reporting all.
set -u
cd "$(dirname "$0")/.."

FAILS=0
WORK="build/lint"
rm -rf "$WORK"
mkdir -p "$WORK"

files() { git ls-files --cached --others --exclude-standard -- "$@" | grep -v -E '^(tt|ip)/' || true; }
report() { if [ "$2" -eq 0 ]; then echo "PASS  $1"; else echo "FAIL  $1"; FAILS=$((FAILS + 1)); fi; }

# VHDL: analyze repeatedly until nothing new succeeds, so file order doesn't matter.
mapfile -t vhdl < <(files '*.vhd' '*.vhdl')
if [ "${#vhdl[@]}" -gt 0 ]; then
    pending=("${vhdl[@]}")
    while :; do
        left=()
        for f in "${pending[@]}"; do
            ghdl -a --std=08 --workdir="$WORK" "$f" 2>"$WORK/last.err" || left+=("$f")
        done
        [ "${#left[@]}" -eq "${#pending[@]}" ] && break
        pending=("${left[@]}")
        [ "${#pending[@]}" -eq 0 ] && break
    done
    rc=0
    for f in "${pending[@]}"; do
        ghdl -a --std=08 --workdir="$WORK" "$f" || rc=1
    done
    report "VHDL analyze (${#vhdl[@]} files)" "$rc"
fi

# SystemVerilog testbenches: parse with xvlog (Vivado). Compiled per file, no elaboration.
mapfile -t sv < <(files '*.sv' '*.svh')
if [ "${#sv[@]}" -gt 0 ]; then
    if command -v xvlog >/dev/null 2>&1; then
        (cd "$WORK" && xvlog --sv --nolog "${sv[@]/#/$OLDPWD/}" >/dev/null)
        report "SV parse (${#sv[@]} files)" $?
    else
        echo "FAIL  SV parse: xvlog not on PATH (source Vivado settings64.sh)"
        FAILS=$((FAILS + 1))
    fi
fi

mapfile -t py < <(files '*.py')
if [ "${#py[@]}" -gt 0 ]; then
    python3 - "${py[@]}" <<'EOF'
import sys
rc = 0
for path in sys.argv[1:]:
    try:
        compile(open(path).read(), path, "exec")
    except SyntaxError as e:
        print(e)
        rc = 1
sys.exit(rc)
EOF
    report "Python compile (${#py[@]} files)" $?
fi

mapfile -t sh < <(files '*.sh' '.githooks/*')
if [ "${#sh[@]}" -gt 0 ]; then
    rc=0
    for f in "${sh[@]}"; do bash -n "$f" || rc=1; done
    if command -v shellcheck >/dev/null 2>&1; then shellcheck -S warning "${sh[@]}" || rc=1; fi
    report "shell syntax (${#sh[@]} files)" "$rc"
fi

mapfile -t tcl < <(files '*.tcl')
if [ "${#tcl[@]}" -gt 0 ]; then
    if command -v tclsh >/dev/null 2>&1; then
        rc=0
        for f in "${tcl[@]}"; do
            echo "if {![info complete [read [open {$f}]]]} {puts {incomplete: $f}; exit 1}" | tclsh || rc=1
        done
        report "Tcl parse (${#tcl[@]} files)" "$rc"
    else
        echo "SKIP  Tcl parse: tclsh not on PATH (${#tcl[@]} files)"
    fi
fi

if [ "$FAILS" -gt 0 ]; then echo "lint: $FAILS category(ies) failed"; exit 1; fi
echo "lint: clean"
