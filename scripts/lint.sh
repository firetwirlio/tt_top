#!/usr/bin/env bash
# Lint everything that exists: VHDL (GHDL analyze, VHDL-2008), SystemVerilog (xvlog parse),
# FPGA VHDL that uses Xilinx primitives (xvhdl), Python (compile), shell (bash -n, shellcheck
# if installed), Tcl (tclsh parse if installed). Skips tt/ and ip/ (not ours).
# Exits 1 if any category failed, after reporting all.
#
# LINT_SCOPE picks the categories, because the container has no Vivado:
#   all (default)  everything, on one machine
#   container      GHDL, Python, shell, Tcl   (make lint runs this in the container ...)
#   host           xvlog (SV), xvhdl (fpga/)  (... and this on the host)
# A category whose tool is missing fails; it is never skipped.
set -u
cd "$(dirname "$0")/.."

SCOPE="${LINT_SCOPE:-all}"
case "$SCOPE" in
    all | container | host) ;;
    *) echo "lint: unknown LINT_SCOPE '$SCOPE' (all, container, host)" >&2; exit 2 ;;
esac
want() { [ "$SCOPE" = all ] || [ "$SCOPE" = "$1" ]; }

FAILS=0
WORK="build/lint-$SCOPE"
rm -rf "$WORK"
mkdir -p "$WORK"

report() { if [ "$2" -eq 0 ]; then echo "PASS  $1"; else echo "FAIL  $1"; FAILS=$((FAILS + 1)); fi; }
need() {
    if command -v "$1" >/dev/null 2>&1; then return 0; fi
    echo "FAIL  $2: $1 not on PATH${3:+ ($3)}"
    FAILS=$((FAILS + 1))
    return 1
}

# macOS ships Bash 3.2 without mapfile. Read Git's NUL-delimited inventory
# once so enumeration errors are fatal and spaces in paths are preserved.
vhdl=(); vhdl_fpga=(); sv=(); py=(); sh=(); tcl=()
if ! git ls-files --cached --others --exclude-standard -z > "$WORK/files"; then
    echo "lint: cannot enumerate source files" >&2
    exit 1
fi
while IFS= read -r -d '' path; do
    case "$path" in
        tt/*|ip/*) ;;
        fpga/*.vhd|fpga/*.vhdl) vhdl_fpga+=("$path") ;;
        *.vhd|*.vhdl) vhdl+=("$path") ;;
        *.sv|*.svh) sv+=("$path") ;;
        *.py) py+=("$path") ;;
        *.sh|.githooks/*) sh+=("$path") ;;
        *.tcl) tcl+=("$path") ;;
    esac
done < "$WORK/files"

# VHDL: analyze repeatedly until nothing new succeeds, so file order doesn't matter.
if want container && [ "${#vhdl[@]}" -gt 0 ] && need ghdl "VHDL analyze"; then
    pending=("${vhdl[@]}")
    rc=0
    while :; do
        left=()
        for f in "${pending[@]}"; do
            ghdl -a --std=08 --workdir="$WORK" "$f" 2>"$WORK/last.err" || left+=("$f")
        done
        [ "${#left[@]}" -eq 0 ] && break
        if [ "${#left[@]}" -eq "${#pending[@]}" ]; then
            for f in "${left[@]}"; do
                ghdl -a --std=08 --workdir="$WORK" "$f" || rc=1
            done
            break
        fi
        pending=("${left[@]}")
    done
    report "VHDL analyze (${#vhdl[@]} files)" "$rc"
fi

# FPGA VHDL: xvhdl knows unisim. Same fixpoint loop for file order. The other VHDL goes in
# too, because FPGA tops instantiate it (e.g. the HIL plant).
if want host && [ "${#vhdl_fpga[@]}" -gt 0 ] \
        && need xvhdl "FPGA VHDL analyze" "source Vivado settings64.sh"; then
    pending=("${vhdl_fpga[@]}")
    if [ "${#vhdl[@]}" -gt 0 ]; then pending+=("${vhdl[@]}"); fi
    rc=0
    while :; do
        left=()
        for f in "${pending[@]}"; do
            (cd "$WORK" && xvhdl --2008 --nolog "$OLDPWD/$f" >/dev/null 2>&1) || left+=("$f")
        done
        [ "${#left[@]}" -eq 0 ] && break
        if [ "${#left[@]}" -eq "${#pending[@]}" ]; then
            for f in "${left[@]}"; do
                (cd "$WORK" && xvhdl --2008 --nolog "$OLDPWD/$f") || rc=1
            done
            break
        fi
        pending=("${left[@]}")
    done
    report "FPGA VHDL analyze (${#vhdl_fpga[@]} files + ${#vhdl[@]} dependencies)" "$rc"
fi

# SystemVerilog testbenches: parse with xvlog (Vivado). Compiled per file, no elaboration.
if want host && [ "${#sv[@]}" -gt 0 ] && need xvlog "SV parse" "source Vivado settings64.sh"; then
    (cd "$WORK" && xvlog --sv --nolog "${sv[@]/#/$OLDPWD/}" >/dev/null)
    report "SV parse (${#sv[@]} files)" $?
fi

if want container && [ "${#py[@]}" -gt 0 ]; then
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

if want container && [ "${#sh[@]}" -gt 0 ]; then
    rc=0
    for f in "${sh[@]}"; do bash -n "$f" || rc=1; done
    if command -v shellcheck >/dev/null 2>&1; then shellcheck -S warning "${sh[@]}" || rc=1; fi
    report "shell syntax (${#sh[@]} files)" "$rc"
fi

if want container && [ "${#tcl[@]}" -gt 0 ]; then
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

if [ "$FAILS" -gt 0 ]; then echo "lint: $FAILS category(ies) failed ($SCOPE)"; exit 1; fi
echo "lint: clean ($SCOPE)"
