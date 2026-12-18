#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
#
# Tests the argument validation of the privileged helper scripts WITHOUT root and without touching the
# SMC: it extracts the validation code from the real scripts and feeds it hostile input.
#   Scripts/test-helper.sh
set -u
cd "$(dirname "$0")/.."

HELPER="App/Bundle/Helper/leanmac-power"
INSTALL="App/Bundle/Helper/install-helper.sh"
fails=0
checks=0

ok()   { checks=$((checks + 1)); }
bad()  { checks=$((checks + 1)); fails=$((fails + 1)); echo "FAIL: $*"; }

# --- valid_limit(): only integers 20..100 -----------------------------------------------------------
eval "$(sed -n '/^valid_limit()/,/^}/p' "$HELPER")"

for v in 20 21 50 80 99 100; do valid_limit "$v" && ok || bad "valid_limit rejected $v"; done
for v in "" 0 19 101 1000 -5 +50 5.5 " 50" "50 " "a" "50;id" '$(id)' 'a[$(id)]' '`id`' "50&&id" "50|id" "1e2" "0x50" "08" ; do
    case "$v" in 08) continue ;; esac   # leading zero is plain decimal 8 -> below 20, covered below
    if valid_limit "$v"; then bad "valid_limit accepted '$v'"; else ok; fi
done
valid_limit 08 && bad "valid_limit accepted 08" || ok

# --- user name rule of install-helper.sh --------------------------------------------------------------
rule=$(sed -n '/^case "\$TARGET_USER" in/,/^esac/p' "$INSTALL")
[ -n "$rule" ] || { echo "FAIL: user-name rule not found in install-helper.sh"; exit 1; }
user_ok() {
    TARGET_USER="$1"
    # the rule runs `exit 1` on rejection: run it in a subshell
    ( eval "$rule" ) >/dev/null 2>&1
}
for u in johnny alice_01 a.b-c Z9; do user_ok "$u" && ok || bad "user rule rejected $u"; done
for u in root ALL . .. -x "a b" 'a;b' 'a$(id)' "a'b" 'a"b' 'a\b' 'a/b' 'a*b' 'a,b' 'a:b' "a=b" "$(printf 'a\nb')"; do
    if user_ok "$u"; then bad "user rule accepted '$u'"; else ok; fi
done

# --- structural guarantees ------------------------------------------------------------------------------
grep -q '^export PATH=/usr/bin:/bin:/usr/sbin:/sbin' "$HELPER" && ok || bad "helper must reset PATH"
grep -q 'stat -f %u "\$SMC"' "$HELPER" && ok || bad "helper must require a root-owned smc"
grep -q '\[ -L "\$SMC" \]' "$HELPER" && ok || bad "helper must refuse a symlinked smc"
grep -q '\[ -z "\$TARGET_USER" \]' "$INSTALL" && ok || bad "installer must reject an empty user"
grep -q 'visudo -cf' "$INSTALL" && ok || bad "installer must validate the sudoers rule with visudo"
grep -q 'NOPASSWD: \$POWER' "$INSTALL" && ok || bad "sudoers rule must name exactly the helper"
grep -q 'install -o root -g wheel -m 440' "$INSTALL" && ok || bad "sudoers file must be root:wheel 440"
grep -q 'stat -f %u' "$INSTALL" && ok || bad "installer must require root-owned sources"
INSTALLER_SWIFT="Sources/LeanPlatform/Battery/HelperInstaller.swift"
BUILDER_SWIFT="Sources/LeanDomain/Helper/HelperInstallCommand.swift"
grep -q 'mktemp -d /private/tmp/leanmac.XXXXXX' "$BUILDER_SWIFT" && ok || bad "root temp dir must use an explicit /private/tmp template"
if grep -q 'TMPDIR' "$BUILDER_SWIFT" "$INSTALLER_SWIFT"; then bad "installer must not rely on TMPDIR"; else ok; fi
grep -q '^export TMPDIR=/private/tmp' "$INSTALL" && ok || bad "install-helper.sh must pin TMPDIR"
grep -q 'mktemp "\$DIR/' "$INSTALL" && ok || bad "sudoers temp file must live in the root-owned helper dir"
grep -q 'base64 -D' "$BUILDER_SWIFT" && ok || bad "payload must travel inline (base64)"
# every verb that takes a limit validates it
for verb in charge-off charge-on watchdog; do
    awk -v v="$verb" '$0 ~ "^    " v "\\)" {f=1} f && /valid_limit/ {found=1} END {exit !found}' "$HELPER" \
        && ok || bad "verb $verb does not call valid_limit"
done
# the helper must not evaluate its arguments
if grep -nE '(^|[^a-z])eval[[:space:]]' "$HELPER" | grep -v '^[0-9]*:[[:space:]]*#'; then bad "helper uses eval"; else ok; fi

# --- battery floor: below_floor() with a stubbed battery_level -----------------------------------------
BATTERY_FLOOR=$(sed -n 's/^BATTERY_FLOOR=\([0-9]*\)$/\1/p' "$HELPER")
[ -n "$BATTERY_FLOOR" ] && ok || bad "BATTERY_FLOOR not found in helper"
eval "$(sed -n '/^below_floor()/,/^}/p' "$HELPER")"
battery_level() { printf '%s' "$LEVEL"; }
floor_for() { LEVEL="$1"; below_floor; }
for lvl in 0 1 5 9 10; do floor_for "$lvl" && ok || bad "below_floor rejected $lvl"; done
for lvl in 11 20 50 100 ""; do if floor_for "$lvl"; then bad "below_floor accepted '$lvl'"; else ok; fi; done
for lvl in "x" "5;id" '$(id)' "-1" "5 0"; do if floor_for "$lvl"; then bad "below_floor accepted junk '$lvl'"; else ok; fi; done
# the floor sits below every level the app ever targets (calibration 20%, hold 50-70%, charge limit 80-100%)
[ "$BATTERY_FLOOR" -lt 20 ] && ok || bad "BATTERY_FLOOR must stay under 20"
# the floor is enforced where it matters
awk '/^    discharge-on\)/ {f=1} f && /below_floor/ {found=1} /^    discharge-off\)/ {f=0} END {exit !found}' "$HELPER" \
    && ok || bad "discharge-on must refuse below the floor"
awk '/^    watchdog\)/ {f=1} f && /below_floor && adapter_disabled/ {found=1} /^    version\)/ {f=0} END {exit !found}' "$HELPER" \
    && ok || bad "watchdog must release the adapter below the floor"
# check_key_exists: real smc prints an error WITHOUT the key name for a missing key, and "bytes" with it for a present one
eval "$(sed -n '/^check_key_exists()/,/^}/p' "$HELPER")"
SMC=$(mktemp); trap 'rm -f "$SMC"' EXIT; chmod +x "$SMC"
printf '#!/bin/sh\necho "Error: SMCReadKey() = e00002c2"\n' > "$SMC"; check_key_exists CHIE && bad "missing key reported present" || ok
printf '#!/bin/sh\necho "  CHIE  [hex_]  (bytes 00)"\n' > "$SMC"; check_key_exists CHIE && ok || bad "present key reported missing"
printf '#!/bin/sh\necho "  CHIE  no data"\n' > "$SMC"; check_key_exists CHIE && bad "'no data' reported present" || ok

# --- lid-closed awake mode ------------------------------------------------------------------------------
awk '/^    lid-awake-on\)/ {f=1} f && /case "\$MODE" in ac\|any\)/ {found=1} /^    lid-awake-off\)/ {f=0} END {exit !found}' "$HELPER" \
    && ok || bad "lid-awake-on must accept only the modes ac and any"
for check in client_identity below_floor on_battery_power start_watchdog; do
    awk -v c="$check" '/^    lid-awake-on\)/ {f=1} f && index($0, c) {found=1} /^    lid-awake-off\)/ {f=0} END {exit !found}' "$HELPER" \
        && ok || bad "lid-awake-on must call $check"
done
awk '/^    watchdog\)/ {f=1} f && /lid_awake_restore/ {n++} /^    version\)/ {f=0} END {exit !(n >= 2)}' "$HELPER" \
    && ok || bad "watchdog must restore sleep both below the floor and when LeanMac is gone"
grep -q 'adapter_disabled || lid_awake_active || stop_watchdog' "$HELPER" && ok || bad "charge-on must keep the watchdog while the lid mode is on"
grep -q 'pmset -a disablesleep 0' "$HELPER" && ok || bad "helper must be able to restore sleep"
awk '/^lid_awake_restore\(\)/ {f=1} f && /pmset sleepnow/ {found=1} f && /^}/ {f=0} END {exit !found}' "$HELPER" \
    && ok || bad "ending the lid mode with the lid closed on battery must put the Mac to sleep"
awk '/^lid_awake_restore\(\)/ {f=1} f && /lid_closed && on_battery_power && ! adapter_disabled/ {found=1} f && /^}/ {f=0} END {exit !found}' "$HELPER" \
    && ok || bad "sleepnow must only run with the lid closed, on battery, and not during a LeanMac discharge"
awk '/^lid_awake_restore\(\)/ {f=1} f && /\[ "\$mode" = "ac" \] \|\| below_floor/ {found=1} f && /^}/ {f=0} END {exit !found}' "$HELPER" \
    && ok || bad "sleepnow must only follow the adapter-only mode or the battery floor, never a quit in mode any"
grep -q '\$POWER lid-awake-on \*, \$POWER lid-awake-off' "$INSTALL" && ok || bad "sudoers rule must allow exactly the lid-awake verbs"
grep -q '"\$p" lid-awake-off || true' "$BUILDER_SWIFT" && ok || bad "uninstall must restore sleep"

# --- watchdog rebinding: keep it for the same LeanMac process, replace it for an earlier one ---------------
sed_expr=$(sed -n "s/.*sed -n '\(s\/.* watchdog .*\)'\$/\1/p" "$HELPER" | head -1)
[ -n "$sed_expr" ] && ok || bad "watchdog_args sed expression not found"
line='/bin/bash /Library/PrivilegedHelperTools/com.local.leanmac.power watchdog none 1234 Fri Dec  4 13:58:04 2026'
[ "$(printf '%s\n' "$line" | sed -n "$sed_expr")" = "none 1234" ] && ok || bad "watchdog_args does not parse the command line"
eval "$(sed -n '/^start_watchdog()/,/^}/p' "$HELPER")"
WD_PIDFILE=$(mktemp); trap 'rm -f "$SMC" "$WD_PIDFILE"' EXIT
watchdog_alive() { return 0; }
stop_watchdog() { stopped=1; }
nohup() { :; }
rebind_case() {   # current-args new-limit new-pid expected(keep|replace)
    current_args="$1"; watchdog_args() { printf '%s' "$current_args"; }
    stopped=0; : > "$WD_PIDFILE"
    start_watchdog "$2" "$3" "start"
    if [ "$stopped" = 0 ] && [ ! -s "$WD_PIDFILE" ]; then got=keep; else got=replace; fi
    [ "$got" = "$4" ] && ok || bad "start_watchdog '$1' + '$2 $3': expected $4, got $got"
}
rebind_case "80 111"   100  111 keep      # same client, existing charge watchdog
rebind_case "80 111"   none 111 keep      # lid mode joins a charge watchdog
rebind_case "none 111" none 111 keep      # lid mode again
rebind_case "none 111" 80   111 replace   # charge lock needs a limit to restore
rebind_case "80 999"   80   111 replace   # watchdog of an earlier LeanMac process
rebind_case "none 999" none 111 replace
grep -q '\[ "\$LIMIT" = "none" \] && exit 0' "$HELPER" && ok || bad "a lid-only watchdog must not run charge-on when LeanMac is gone"
grep -q 'on_battery_power && ! adapter_disabled' "$HELPER" && ok || bad "adapter-only mode must ignore LeanMac's own CHIE discharge"

# --- smc tool (App/Bundle/Helper/smc.swift): allowlist and input validation, macOS only ---------------------
# Uses only reads and the -n dry run, so it never writes the SMC, even when run as root.
SMC_SRC="App/Bundle/Helper/smc.swift"
[ -f "$SMC_SRC" ] && ok || bad "smc tool source missing"
[ ! -e ThirdParty/smc ] && ok || bad "the vendored smcFanControl tool must stay removed"
if command -v xcrun >/dev/null 2>&1; then
    TOOL_DIR=$(mktemp -d)
    trap 'rm -f "$SMC" "$WD_PIDFILE"; rm -rf "$TOOL_DIR"' EXIT
    if Scripts/build-smc.sh "$TOOL_DIR/smc" >/dev/null 2>&1; then
        ok
        T="$TOOL_DIR/smc"
        rejects() { "$T" "$@" >/dev/null 2>&1; [ $? -eq 2 ] && ok || bad "smc accepted: $*"; }
        dry_ok() { "$T" -k "$1" -n "$2" >/dev/null 2>&1 && ok || bad "smc dry run rejected $1 $2"; }
        # keys outside the charge allowlist, including fans and the Intel BCLM
        for k in F0Md F0Tg FS!\  BCLM CH0D chie CHI "CHIE " "" "$(printf 'CH\nE')"; do rejects -k "$k" -r; done
        rejects -k CHLT -n 50                      # read only
        # malformed or disallowed values
        for v in "" 0 0g 8 088 "08 " " 08" 01 FF 0800 '$(id)'; do rejects -k CHIE -n "$v"; done
        for v in 01 01000001 02000000 00000001; do rejects -k CHTE -n "$v"; done
        for v in 00000000 65000000 50000001 50; do rejects -k bfD0 -n "$v"; done
        rejects -k CHIE -x 08; rejects -k CHIE; rejects; rejects -k CHIE -r extra
        # every key/value the helper writes literally, and every limit it can compute, passes the allowlist
        while read -r key val; do dry_ok "$key" "$val"; done < <(
            grep -oE '"\$SMC" -k [A-Za-z0-9]{4} -w [0-9A-Fa-f]+' "$HELPER" | awk '{print $3, $5}' | sort -u)
        for lim in 20 50 80 97 100; do
            dry_ok bfD0 "$(printf '%02x000000' "$lim")"
            lower=$((lim > 4 ? lim - 3 : lim)); dry_ok bfE0 "$(printf '%02x000000' "$lower")"
        done
        # every key the helper touches is readable
        for k in $(grep -oE '(-k|check_key_exists) "?[A-Za-z0-9]{4}"?' "$HELPER" | grep -oE '[A-Za-z0-9]{4}"?$' | tr -d '"' | sort -u); do
            out=$("$T" -k "$k" -r 2>&1); [ $? -ne 2 ] && ok || bad "smc refuses helper key $k: $out"
        done
        # a missing or unreadable key never prints its own name (check_key_exists relies on it)
        out=$("$T" -k CH0C -r 2>&1) || { echo "$out" | grep -q CH0C && bad "error output names the key" || ok; }
    else
        bad "Scripts/build-smc.sh failed"
    fi
else
    echo "skip: smc tool tests need macOS (xcrun)"
fi

echo "$checks checks, $fails failed"
[ "$fails" -eq 0 ]
