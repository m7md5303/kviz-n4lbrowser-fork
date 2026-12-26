#!/bin/sh
# Equivalence test of scripts/patch_soc.py --singleclk.          usage: ./run.sh [patched soc.v]
#
# patch_soc.py --singleclk replaces ZTAChip's five double-pumped RAM wrappers (ram2r1w_*, ramw_*, ramw2_*; one of
# them is the CPU TCM) with single-clock RAMs. This test runs the patch on files/soc.v into out/ (or takes an
# already patched soc.v as argument, e.g. a deliberately broken copy) and, for each wrapper, simulates three
# things side by side with the same random stimulus, checking all read ports on every 1x clock edge:
#   - the ORIGINAL wrapper from files/soc.v (1x clock + 2x clock, SYNC_LATCH),
#   - the PATCHED wrapper from the patched soc.v (1x clock only),
#   - a golden model written in the testbench: read-first, 1 cycle latency, byte enables.
# The stimulus aims at the corner cases: reads of the address being written on the same edge (on every read
# port, also on consecutive cycles), reads of the address written one cycle earlier, partial byte enables.
# Both wrappers use the delivered files/DPRAM.v and DPRAM_BE.v; sim_models.v has the memory_sdpram[_be] RAMs
# underneath them (with clock-to-out delay RAM_TCO) and a behavioural SYNC_LATCH.
#
# Why the delay model matters: the original uses the 1x clock as data (address mux select, write enable, latch
# enable) at the same instants the 2x clock samples the RAM. With zero delays the simulation result depends on
# event order (in iverilog the original ram2r1w then fails). On working hardware that clock-as-data copy arrives a little after the clock edge, and the latch
# closes before the RAM read data of the next half cycle arrives. So the original gets a clock_data input driven
# by the 1x clock delayed by CLK_DATA_DLY, with CLK_DATA_DLY < RAM_TCO (with CLK_DATA_DLY > RAM_TCO the latch
# captures the wrong half-cycle read and the original itself fails against the golden model).
#
# Prints one PASS/FAIL line per wrapper; exit status is non-zero on any mismatch. Build products go to out/,
# which is removed afterwards (set KEEP=1 to keep it for debugging).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ZTA="$(cd "$HERE/../../.." && pwd)"      # the "4-ZTAChip Porting" directory
FILES="$ZTA/files"
OUT="$HERE/out"
# random cycles per run (after one warm-up write per address), and the runs per wrapper as
# CLK_DATA_DLY:RAM_TCO:IN_DLY:SEED (ns; clock 10 ns, clock_x2 5 ns; inputs change IN_DLY after the 1x edge)
NCYC="${NCYC:-100000}"
SETTINGS="${SETTINGS:-0.1:0.3:1:1 0.2:0.5:4:777 0.5:2.0:6:12345}"

mkdir -p "$OUT/sim"
[ "${KEEP:-0}" = 1 ] || trap 'rm -rf "$OUT/sim" "$OUT/soc_singleclk.v"; rmdir "$OUT" 2>/dev/null' EXIT

if [ $# -ge 1 ]; then
    PATCHED="$1"
else
    PATCHED="$OUT/soc_singleclk.v"
    python3 "$HERE/../../scripts/patch_soc.py" --singleclk "$FILES/soc.v" "$PATCHED" || exit 1
fi
MODULES="$(python3 "$HERE/gen.py" "$FILES/soc.v" "$PATCHED" "$OUT/sim")" || exit 1

fails=0
for m in $MODULES; do
    d="$OUT/sim/$m"
    verdict=PASS
    details=""
    for s in $SETTINGS; do
        IFS=: read dly tco indly seed <<EOF
$s
EOF
        if iverilog -g2012 -o "$d/sim.vvp" -DCLK_DATA_DLY="$dly" -DRAM_TCO="$tco" -DIN_DLY="$indly" \
               -DSEED="$seed" -DNCYC="$NCYC" "$d/tb.v" "$d/orig.v" "$d/new.v" \
               "$FILES/DPRAM.v" "$FILES/DPRAM_BE.v" "$HERE/sim_models.v" 2> "$d/iverilog.err"; then
            log="$(vvp -n "$d/sim.vvp")"
        else
            log="RESULT FAIL (iverilog): $(head -5 "$d/iverilog.err")"
        fi
        rm -f "$d/sim.vvp"
        result="$(printf '%s\n' "$log" | grep '^RESULT' || echo 'RESULT FAIL (no result line)')"
        case "$result" in
            "RESULT PASS"*) ;;
            *) verdict=FAIL
               printf '%s\n' "--- $m, clock_data delay $dly ns, RAM tco $tco ns, input delay $indly ns, seed $seed:" "$log" ;;
        esac
        details="$details
    clock_data +$dly ns, RAM tco $tco ns, inputs +$indly ns, seed $seed: ${result#RESULT * }"
    done
    [ $verdict = PASS ] || fails=$((fails + 1))
    echo "$verdict $m$details"
done

if [ $fails -ne 0 ]; then
    echo "singleclk: $fails of 5 wrappers FAILED"
    exit 1
fi
echo "singleclk: all 5 wrappers PASS"
