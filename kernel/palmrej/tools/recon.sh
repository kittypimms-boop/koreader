#!/bin/sh
# recon.sh — read-only device recon for palmrej (Kobo Libra Colour).
#
# Prints everything to stdout and writes nothing on the device. Run it from
# the host over SSH and keep the output:
#
#   ssh kobo sh -s < kernel/palmrej/tools/recon.sh > fixtures/captures/recon-$(date +%Y%m%d).txt
#
# Targets busybox ash. Every probe tolerates a missing command or file, so
# one gap never hides the rest. Sections map to the recon checklist
# (Q1–Q7) plus the planner additions R10 (SSH/recovery) and R11 (build
# identity). It never loads modules, grabs devices, or writes sysctls.

EV=${EV:-/dev/input/event1}
EVN=${EV##*/}

section() { printf '\n==================== %s ====================\n' "$1"; }

# run "<command>": print the command, then its output (stdout+stderr).
run() {
    printf '\n$ %s\n' "$1"
    sh -c "$1" 2>&1
    rc=$?
    [ "$rc" -ne 0 ] && printf '[exit %s]\n' "$rc"
    return 0
}

have() { command -v "$1" >/dev/null 2>&1; }

hash_file() {
    # sha256 of a file, by whichever tool exists.
    if have sha256sum; then sha256sum "$1"
    elif have busybox && busybox sha256sum "$1" >/dev/null 2>&1; then busybox sha256sum "$1"
    else echo "no sha256 tool"; fi
}

section "header"
run 'date -u'
run 'id'
echo "EV=$EV"

section "Q1 model"
run 'cat /proc/device-tree/model; echo'
run 'cat /mnt/onboard/.kobo/version; echo'
run 'tail -n 12 /proc/cpuinfo'

section "Q2 kernel"
run 'uname -a'
run 'cat /proc/version'
run 'zcat /proc/config.gz | grep -E "^(# )?CONFIG_(MODULES|MODVERSIONS|MODULE_SIG|MODULE_UNLOAD|MODULE_FORCE|LOCALVERSION|SMP|PREEMPT|HZ=|HZ_|NO_HZ|DEBUG_ATOMIC|LOCKDEP|PROVE_LOCKING|KASAN|INPUT_UINPUT|INPUT_EVDEV|INPUT_MISC|PSTORE|KALLSYMS|DYNAMIC_DEBUG|FTRACE|KPROBES|CC_STACKPROTECTOR|ARM_UNWIND|THUMB2_KERNEL|VFP|NEON)"'

section "R11 build identity"
run 'uname -r'
printf '\n$ sha256 /proc/version\n'; hash_file /proc/version
printf '\n$ sha256 /proc/config.gz\n'; hash_file /proc/config.gz

section "Q3 modules"
run 'ls /lib/modules/"$(uname -r)"'
run 'cat /proc/modules'
run 'ls -l /drivers/*/ 2>/dev/null || echo "no /drivers"'
run 'find / -xdev -name "*.ko" 2>/dev/null | head -40'

section "R10 tools and recovery"
run 'busybox 2>&1 | head -2'
for a in insmod rmmod lsmod modinfo modprobe setsid nohup timeout sha256sum evtest dmesg; do
    if have "$a"; then echo "$a: $(command -v "$a")"; else echo "$a: MISSING"; fi
done
run 'busybox --list 2>/dev/null | grep -E "^(insmod|rmmod|lsmod|modinfo|modprobe|setsid|nohup|timeout|sha256sum)$"'
run 'for f in panic panic_on_oops; do printf "%s=%s writable=" $f "$(cat /proc/sys/kernel/$f)"; [ -w /proc/sys/kernel/$f ] && echo yes || echo no; done'
run 'ls /sys/fs/pstore 2>/dev/null; mount | grep -i pstore || echo "pstore not mounted"'
run 'df -h /mnt/onboard /tmp 2>/dev/null'

section "R10 SSH server origin"
# Which sshd/dropbear runs, its command line and its parent: one started by
# KOReader dies with it; one started at boot survives a KOReader crash.
run 'for p in /proc/[0-9]*; do c=$( (tr "\0" " " < $p/cmdline) 2>/dev/null); case "$c" in *dropbear*|*sshd*|*telnetd*) pp=$(awk "/^PPid/{print \$2}" $p/status); pc=$( (tr "\0" " " < /proc/$pp/cmdline) 2>/dev/null); echo "pid=${p#/proc/} ppid=$pp cmd=[$c] parent=[$pc]";; esac; done'
run 'ps 2>/dev/null | grep -E "koreader|reader.lua|nickel|dropbear|sshd|telnetd|MiniClock" | grep -v grep'

section "network"
run 'ip -4 addr 2>/dev/null || ifconfig'
run 'cat /sys/class/net/wlan0/address 2>/dev/null; cat /sys/class/net/eth0/address 2>/dev/null'
run 'ip route 2>/dev/null || route -n'

section "Q5 digitizer chip and driver"
run 'for d in /sys/bus/i2c/devices/*; do printf "%s name=%s driver=%s\n" "${d##*/}" "$(cat $d/name 2>/dev/null)" "$(readlink $d/driver 2>/dev/null | sed "s#.*/##")"; done'
run 'ls /sys/bus/i2c/drivers'
run "cat /sys/class/input/$EVN/device/name"
run "readlink -f /sys/class/input/$EVN/device"
run 'dmesg | grep -i -E "elan|ekth|touch|digitiz|stylus|pen" | tail -40'
run 'ls /sys/firmware/devicetree/base'

section "Q6 input devices and handlers"
run 'cat /proc/bus/input/devices'
run 'cat /proc/bus/input/handlers'
for f in ev key abs msc; do run "cat /sys/class/input/$EVN/device/capabilities/$f"; done
run "cat /sys/class/input/$EVN/device/properties"
run "ls /sys/class/input/$EVN/device/"

section "grab and readers"
# Who has the digitizer open. A grab itself is not visible from userspace;
# MiniClock is the known grabber (see doc 04 gap 1).
run "for p in /proc/[0-9]*; do ls -l \$p/fd 2>/dev/null | grep -q \"$EV\" && echo \"open by pid=\${p#/proc/} cmd=\$( (tr '\\0' ' ' < \$p/cmdline) 2>/dev/null)\"; done; true"
run 'ls -d /tmp/MiniClock /usr/local/MiniClock 2>/dev/null && echo "MiniClock present -> KOReader may EVIOCGRAB" || echo "no MiniClock"'

section "Q7 axes (evtest query, if present)"
if have evtest; then
    for ax in ABS_MT_TOUCH_MAJOR ABS_MT_TOOL_TYPE ABS_MT_PRESSURE ABS_MT_SLOT; do
        run "evtest --query $EV EV_ABS $ax; echo \"$ax query rc=\$?\""
    done
else
    echo "evtest not installed: record traces from the host side instead (see below)"
fi

section "next: traces (manual, not run here)"
cat <<'EOF'
Record three traces with `evtest /dev/input/event1` (never --grab), Ctrl-C after each:
  1. pen hover, write, lift, then move out of hover range
  2. palm resting on the screen while writing with the pen
  3. finger taps and drags
Save each as fixtures/captures/<n>-<name>.evtest.txt.
EOF
