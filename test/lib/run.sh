#!/usr/bin/env bash
# Checks wimguardium/lib.sh: settings, safe file replacement, folder swaps and answer files.
set -u
. "$(dirname "$0")/../../wimguardium/lib.sh"
fails=0
check(){ if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: got '$2', want '$3'"; fails=$((fails+1)); fi; }

X=" TRUE "; setting_bool X false && r=yes || r=no; check "bool true (spaces, case)" "$r" yes
unset X;    setting_bool X false && r=yes || r=no; check "bool default false" "$r" no
unset X;    setting_bool X true && r=yes || r=no;  check "bool default true" "$r" yes
X=Auto;     check "choice valid"   "$(setting_choice X menu menu auto 2>/dev/null)" auto
X=bogus;    check "choice invalid" "$(setting_choice X menu menu auto 2>/dev/null)" menu
X=bogus;    check "choice warns"   "$(setting_choice X menu menu auto 2>&1 >/dev/null | grep -c WARNING)" 1
unset X;    check "choice empty"   "$(setting_choice X menu menu auto 2>&1)" menu

d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
echo one > "$d/a"; put "$d/a" "$d/sub/b"; check "put creates" "$(cat "$d/sub/b")" one
t1=$(stat -c %i "$d/sub/b"); put "$d/a" "$d/sub/b"; check "put leaves an identical file alone" "$(stat -c %i "$d/sub/b")" "$t1"
echo two > "$d/a"; put "$d/a" "$d/sub/b"; check "put replaces" "$(cat "$d/sub/b")" two
echo three | write_atomic "$d/c"; check "write_atomic" "$(cat "$d/c")" three
mkdir -p "$d/new" "$d/dest"; echo n > "$d/new/f"; echo o > "$d/dest/old"
swap_dir "$d/new" "$d/dest"; check "swap_dir" "$(ls "$d/dest")" f
check "swap_dir cleans up" "$(ls -d "$d"/dest.old "$d"/new 2>/dev/null | wc -l)" 0

a="$d/answers"; mkdir -p "$a"
answer_pick "$a" >/dev/null; check "answer_pick none" "$?" 1
echo '<unattend/>' > "$a/x.xml"; check "answer_pick the only xml" "$(answer_pick "$a")" "$a/x.xml"
echo '<unattend/>' > "$a/y.xml"; answer_pick "$a" >/dev/null; check "answer_pick several" "$?" 2
echo '<unattend/>' > "$a/autounattend.xml"; check "answer_pick autounattend.xml first" "$(answer_pick "$a")" "$a/autounattend.xml"
L='https://schneegans.de/windows/unattend-generator/?LanguageMode=Unattended&UILanguage=en-US&Password=a<b'
printf '<?xml version="1.0" encoding="utf-8"?>\r\n<unattend xmlns="urn:schemas-microsoft-com:unattend">\r\n\t<!--%s-->\r\n</unattend>\r\n' "$L" > "$d/s.xml"
check "schneegans_link" "$(schneegans_link "$d/s.xml")" "$L"
printf '<?xml version="1.0"?>\n<!-- my notes -->\n<unattend><!--%s--></unattend>\n' "$L" > "$d/s2.xml"
schneegans_link "$d/s2.xml" >/dev/null; check "schneegans_link only the first comment" "$?" 1
printf '<!--https://example.com/windows/unattend-generator/?a=b-->\n<unattend/>\n' > "$d/s3.xml"
schneegans_link "$d/s3.xml" >/dev/null; check "schneegans_link other site" "$?" 1
printf '<!--%s-->\n<unattend/>\n' "$L" > "$d/s4.xml"
schneegans_link "$d/s4.xml" >/dev/null; check "schneegans_link before the root" "$?" 0
[ "$fails" -eq 0 ] || exit 1
