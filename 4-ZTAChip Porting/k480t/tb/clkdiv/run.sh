#!/usr/bin/env bash
# Checks that scripts/patch_soc.py --clk-main-div N keeps the two SoC blocks that count clk_main cycles for real
# time correct when clk_main = 1000 MHz / N:
#  - the SoC UART (uart_115200 in files/soc.v) at 115200 baud: module uart_115200 + its FIFO, simulated with
#    tb_uart.v at a clk_main period of N ns (TX baud and decode, RX at 115200 and +-2 %);
#  - the timer (APB TIME register, module timer) at 1 tick per ms: tb_timer.v.
# Then negative controls: the unpatched modules (made for 100 MHz) at 83.333 MHz must fail (UART ~96000 baud,
# timer 1.2 ms per tick), showing that the tests notice a wrong period.
#   tb/clkdiv/run.sh            (from any directory; needs python3 and iverilog)
#   KEEP_OUT=1 tb/clkdiv/run.sh keeps the build products in tb/clkdiv/out/
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
K480T="$(cd "$HERE/../.." && pwd)"
ZTA="$(cd "$HERE/../../.." && pwd)"      # "4-ZTAChip Porting": the delivered design
OUT="$HERE/out"
DIVS="9 10 12 14"

rm -rf "$OUT" && mkdir -p "$OUT" || exit 1
[ "${KEEP_OUT:-0}" = 1 ] || trap 'rm -rf "$OUT"' EXIT

# extract <module> from <file>: from the line "module <name>" to the next "endmodule"
extract() {
    awk -v m="module $1" '$0 == m { p = 1 } p { print } p && /^endmodule/ { exit }' "$2"
}

# simulate <soc.v> <clk_main period in ns> <name>: prints the testbench's PASS/FAIL line first, then its detail lines
simulate() {
    local soc="$1" clk="$2" v="$OUT/uart_$3.v"
    extract uart_115200 "$soc" > "$v"
    for fifo in $(grep -o '^  scfifo_[0-9A-Za-z_]* ' "$v" | sort -u); do extract "$fifo" "$soc" >> "$v"; done
    grep -q '^module scfifo_' "$v" || { echo "FAIL $3: uart_115200 or its FIFO not found in $soc"; return 1; }
    iverilog -g2012 -DCLK_NS="$clk" -o "$OUT/tb_$3.vvp" "$HERE/tb_uart.v" "$v" \
        "$ZTA/files/DPRAM.v" "$ZTA/files/memory_sdpram.v" || { echo "FAIL $3: iverilog"; return 1; }
    local log; log="$(vvp -n "$OUT/tb_$3.vvp")"
    grep -E '^(PASS|FAIL) ' <<< "$log" || echo "FAIL $3: no result from the testbench"
    grep '^  ' <<< "$log"
}

# simulate_timer <soc.v> <clk_main period in ns> <name>: prints the PASS/FAIL line
simulate_timer() {
    local v="$OUT/timer_$3.v"
    extract timer "$1" > "$v"
    grep -q '^module timer' "$v" || { echo "FAIL $3: module timer not found in $1"; return 1; }
    iverilog -g2012 -DCLK_NS="$2" -o "$OUT/tbt_$3.vvp" "$HERE/tb_timer.v" "$v" || { echo "FAIL $3: iverilog"; return 1; }
    vvp -n "$OUT/tbt_$3.vvp" | grep -E '^(PASS|FAIL) ' || echo "FAIL $3: no result from the timer testbench"
}

fails=0
for n in $DIVS; do
    log="$(python3 "$K480T/scripts/patch_soc.py" --clk-main-div "$n" "$ZTA/files/soc.v" "$OUT/soc_div$n.v" 2>&1)" \
        || { echo "FAIL div $n: patch_soc.py: $log"; fails=$((fails + 1)); continue; }
    res="$(simulate "$OUT/soc_div$n.v" "$n" "div$n")"
    bit="$(grep -o '868 -> [0-9]*' <<< "$log" || echo 868)"
    echo "div $(printf %2d "$n") (${bit##* } cycles/bit): $res"
    case "$res" in PASS*) ;; *) fails=$((fails + 1)) ;; esac
    res="$(simulate_timer "$OUT/soc_div$n.v" "$n" "div$n")"
    echo "div $(printf %2d "$n") timer: $res"
    case "$res" in PASS*) ;; *) fails=$((fails + 1)) ;; esac
    rm -f "$OUT/soc_div$n.v"
done

# negative control: delivered soc.v (bit period for 100 MHz) clocked at 83.333 MHz (12 ns)
res="$(simulate "$ZTA/files/soc.v" 12 unpatched)"
case "$res" in
    "FAIL clk_main"*) res="${res%%$'\n'*}"; echo "PASS negative control, unpatched (868 cycles/bit) at 83.333 MHz is rejected: ${res#FAIL }" ;;
    *) echo "FAIL negative control, unpatched at 83.333 MHz was not rejected: $res"; fails=$((fails + 1)) ;;
esac

res="$(simulate_timer "$ZTA/files/soc.v" 12 unpatched)"
case "$res" in
    "FAIL clk_main"*) echo "PASS negative control, unpatched timer at 83.333 MHz is rejected: ${res#FAIL }" ;;
    *) echo "FAIL negative control, unpatched timer at 83.333 MHz was not rejected: $res"; fails=$((fails + 1)) ;;
esac

[ "$fails" = 0 ] && echo "clkdiv: all passed" || echo "clkdiv: $fails case(s) failed"
[ "$fails" = 0 ]
