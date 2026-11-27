#!/bin/sh
# Play or capture a burst on the Pluto, then restore the radio settings.
set -eu
cd "$1"
role=$2
# The controller puts each burst in its own directory. Old ready/done files
# would release a wait immediately and pair the wrong transmit and capture.
for marker in tx.ready tx.done rx.ready rx.go; do
    [ ! -e "$marker" ] || { echo "Use a fresh burst directory" >&2; exit 2; }
done
case $role in
    tx)
        bytes=$(wc -c < tx.iq)
        samples=$((bytes / 4))
        [ "$((bytes % 4))" -eq 0 ] || exit 2
        [ "$samples" -ge 7200 ] && [ "$samples" -le 1048576 ] || exit 2
        ;;
    rx)
        capture=${4:-65536}
        [ "$capture" -ge 65536 ] && [ "$capture" -le 2097152 ] || exit 2
        ;;
    *) exit 2 ;;
esac
for dev in /sys/bus/iio/devices/iio:device*; do
    case "$(cat "$dev/name")" in
        ad9361-phy) phy=$dev;;
        cf-ad9361-dds-core-lpc) dds=$dev;;
        cf-ad9361-lpc) adc=$dev;;
    esac
done
get() { cat "$1" | cut -d' ' -f1; }
save() { get "$1" > "orig.${1##*/}"; }
restore_attr() { cat "orig.${1##*/}" > "$1"; }
put() { echo "$2" > "$1"; }
wait_mark() {
    n=0
    while [ ! -f "$1" ]; do
        n=$((n+1)); [ "$n" -le "$2" ] || return 1
        usleep 10000
    done
}
case $role in
tx) prefix=out; lo=$phy/out_altvoltage1_TX_LO;;
rx) prefix=in; lo=$phy/out_altvoltage0_RX_LO;;
*) exit 2;;
esac
rate=$phy/${prefix}_voltage_sampling_frequency
bw=$phy/${prefix}_voltage_rf_bandwidth
gain=$phy/out_voltage0_hardwaregain
mode=$phy/in_voltage0_gain_control_mode
test "$(cat "$adc/buffer/enable")" = 0
test "$(cat "$dds/buffer/enable")" = 0
for f in "$rate" "$bw" "${lo}_frequency" "${lo}_powerdown"; do save "$f"; done
if [ "$role" = tx ]; then
    save "$gain"
    for f in "$dds"/out_altvoltage*_raw; do save "$f"; done
else
    save "$mode"
    save "$phy/in_voltage0_hardwaregain"
fi
sender=
restore() {
    set +e
    if [ -n "$sender" ]; then kill -TERM "$sender" 2>/dev/null; wait "$sender" 2>/dev/null; fi
    if [ "$role" = tx ]; then put "${lo}_powerdown" 1; fi
    restore_attr "$rate"
    restore_attr "$bw"
    restore_attr "${lo}_frequency"
    if [ "$role" = tx ]; then
        for f in "$dds"/out_altvoltage*_raw; do restore_attr "$f"; done
        restore_attr "$gain"
    else
        restore_attr "$mode"
        if [ "$(cat orig.in_voltage0_gain_control_mode)" = manual ]; then restore_attr "$phy/in_voltage0_hardwaregain"; fi
    fi
    restore_attr "${lo}_powerdown"
}
trap restore EXIT
trap 'exit 130' HUP INT TERM
if [ "$role" = tx ]; then
    put "${lo}_powerdown" 1
    put "$gain" "$3"
    for f in "$dds"/out_altvoltage*_raw; do put "$f" 0; done
else
    put "$mode" fast_attack
fi
put "$rate" 5000000
put "$bw" 5000000
put "${lo}_frequency" 2450000000
put "${lo}_powerdown" 0
echo "$role LO=$(get "${lo}_frequency") rate=$(get "$rate") bw=$(get "$bw")"
if [ "$role" = tx ]; then
    iio_writedev -u local: -c -b "$samples" cf-ad9361-dds-core-lpc voltage0 voltage1 < tx.iq &
    sender=$!
    n=0
    while [ "$(cat "$dds/buffer/enable")" != 1 ]; do
        kill -0 "$sender"; n=$((n+1)); [ "$n" -le 50 ] || exit 1; usleep 10000
    done
    usleep 30000
    touch tx.ready
    wait_mark tx.done 160
    kill -0 "$sender"
else
    touch rx.ready
    wait_mark rx.go 400
    iio_readdev -u local: -T 3000 -b "$capture" -s "$capture" cf-ad9361-lpc voltage0 voltage1 > rx.iq
    wc -c rx.iq
fi
