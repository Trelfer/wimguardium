#!/usr/bin/env bash
# Checks wimguardium/answerfile-build against a synthetic Schneegans-like answer file.
#   bash test/answerfile/run.sh      (needs xmlstarlet)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../.." && pwd)
ab="$repo/wimguardium/answerfile-build"; in="$here/schneegans-like.xml"
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
fail(){ echo "FAIL: $*" >&2; exit 1; }
N='-N u=urn:schemas-microsoft-com:unattend'
pe(){ xmlstarlet sel -T $N -t -m '//u:settings[@pass="windowsPE"]//u:RunSynchronousCommand' -v 'u:Order' -o '|' -v 'u:Path' -n "$1"; }
fl(){ xmlstarlet sel -T $N -t -m '//u:FirstLogonCommands/u:SynchronousCommand' -v 'u:Order' -o '|' -v 'u:CommandLine' -n "$1"; }

cmd='powershell.exe -NoProfile -File "C:\Windows\Setup\Scripts\stage.ps1" -Include "A & <B>"'
res=$("$ab" --block-wpbt --first-logon "$cmd" "$in" "$w/out/served.xml")
[ "$res" = "changed wpbt first-logon" ] || fail "status: $res"
xmlstarlet val -q -w "$w/out/served.xml" || fail "output is not well-formed XML"

# windowsPE: orders 1..6 in sequence; the two WPBT commands sit just before the reboot line;
# the pe.cmd call is left as it is.
mapfile -t p < <(pe "$w/out/served.xml")
[ "${#p[@]}" = 6 ] || fail "expected 6 windowsPE commands, got ${#p[@]}"
for i in 0 1 2 3 4 5; do [ "${p[i]%%|*}" = $((i + 1)) ] || fail "windowsPE order ${p[i]%%|*} at position $((i + 1))"; done
[[ "${p[2]}" == *'Blocking software installs pushed by the firmware'* ]] || fail "WPBT message not 3rd"
[[ "${p[3]}" == *'DisableWpbtExecution /t REG_DWORD /d 1'* ]] || fail "WPBT registry line not 4th"
[[ "${p[4]}" == *'echo:wpeutil.exe reboot'* ]] || fail "reboot line not 5th"
[[ "${p[5]}" == *'|cmd.exe /c "X:\pe.cmd"' ]] || fail "pe.cmd call changed"

# FirstLogon: our command first (text round-trips through XML escaping), then the file's own.
mapfile -t f < <(fl "$w/out/served.xml")
[ "${f[0]}" = "1|$cmd" ] || fail "first FirstLogon command: ${f[0]}"
[ "${f[1]}" = "2|cmd.exe /c echo enroll" ] && [ "${f[2]}" = "3|cmd.exe /c echo restart" ] || fail "file's own FirstLogon commands not shifted"

# Unchanged on a second run (timestamp kept).
t=$(stat -c %Y "$w/out/served.xml"); sleep 1
res=$("$ab" --block-wpbt --first-logon "$cmd" "$in" "$w/out/served.xml")
[ "$res" = "unchanged wpbt first-logon" ] && [ "$(stat -c %Y "$w/out/served.xml")" = "$t" ] || fail "second run: $res"

# No FirstLogon commands: the block is added where Windows reads it, creating the oobeSystem
# Shell-Setup component (and the pass) where missing; the file's own settings are kept.
shell(){ xmlstarlet sel -T $N -t -v 'count(//u:settings[@pass="oobeSystem"]/u:component[@name="Microsoft-Windows-Shell-Setup"])' "$1"; }
add_case(){  # add_case NAME: $w/NAME.xml in, checks the served copy
  local o="$w/out/$1.xml" r; r=$("$ab" --first-logon "$cmd" "$w/$1.xml" "$o") || fail "$1: exit $?"
  [ "$r" = "changed first-logon" ] || fail "$1: status $r"
  xmlstarlet val -q -w "$o" || fail "$1: output is not well-formed XML"
  mapfile -t f < <(fl "$o"); [ "${#f[@]}" = 1 ] && [ "${f[0]}" = "1|$cmd" ] || fail "$1: FirstLogon commands: ${f[*]}"
  [ "$(shell "$o")" = 1 ] || fail "$1: expected one oobeSystem Shell-Setup component, got $(shell "$o")"
}
cat > "$w/tiny.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
    <settings pass="oobeSystem">
        <component xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <OOBE>
                <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
            </OOBE>
        </component>
    </settings>
    <component xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
        <ConfigureChatAutoInstall>false</ConfigureChatAutoInstall>
    </component>
</unattend>
EOF
add_case tiny
[ "$(xmlstarlet sel -T $N -t -v '//u:settings[@pass="oobeSystem"]//u:HideOnlineAccountScreens' "$w/out/tiny.xml")" = true ] || fail "tiny: own OOBE setting lost"
[ "$(xmlstarlet sel -T $N -t -v 'count(/u:unattend/u:component)' "$w/out/tiny.xml")" = 1 ] || fail "tiny: top-level component changed"
cat > "$w/noshell.xml" <<'EOF'
<unattend xmlns="urn:schemas-microsoft-com:unattend">
	<settings pass="oobeSystem">
		<component name="Microsoft-Windows-International-Core" processorArchitecture="arm64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
			<UILanguage>en-US</UILanguage>
		</component>
	</settings>
</unattend>
EOF
add_case noshell
xmlstarlet sel -T $N -t -v '//u:component[@name="Microsoft-Windows-Shell-Setup"]/@processorArchitecture' "$w/out/noshell.xml" | grep -qx arm64 || fail "noshell: architecture not taken from the file"
printf '<unattend xmlns="urn:schemas-microsoft-com:unattend">\n</unattend>\n' > "$w/nooobe.xml"
add_case nooobe

# A file for several processor architectures (Winhance writes amd64, x86 and arm64): our
# command goes first in each one's block, and each keeps its own commands after it.
{ echo '<unattend xmlns="urn:schemas-microsoft-com:unattend">'; echo '	<settings pass="oobeSystem">'
  for a in amd64 x86 arm64; do cat <<EOF
		<component name="Microsoft-Windows-Shell-Setup" processorArchitecture="$a" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
			<FirstLogonCommands>
				<SynchronousCommand wcm:action="add">
					<Order>1</Order>
					<CommandLine>cmd.exe /c echo $a</CommandLine>
				</SynchronousCommand>
			</FirstLogonCommands>
		</component>
EOF
  done; echo '	</settings>'; echo '</unattend>'; } > "$w/arches.xml"
r=$("$ab" --first-logon "$cmd" "$w/arches.xml" "$w/out/arches.xml") || fail "arches: exit $?"
[ "$r" = "changed first-logon" ] || fail "arches: status $r"
for a in amd64 x86 arm64; do
  got=$(xmlstarlet sel -T $N -t -m "//u:component[@processorArchitecture='$a']//u:SynchronousCommand" -v 'u:Order' -o '|' -v 'u:CommandLine' -n "$w/out/arches.xml" | paste -sd ';')
  [ "$got" = "1|$cmd;2|cmd.exe /c echo $a" ] || fail "arches: $a got $got"
done

# A file on one line (Atlas Manager writes its answer file so) that declares wcm only on its
# own commands: the copy is indented, our command goes first and declares wcm itself, and the
# file's settings are kept.
printf '%s' '<?xml version="1.0" encoding="utf-8"?><unattend xmlns="urn:schemas-microsoft-com:unattend"><settings pass="specialize"><component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"><RunSynchronous><RunSynchronousCommand xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" wcm:action="add"><Order>1</Order><Path>powershell.exe -File "%WINDIR%\AtlasISO\Setup.ps1"</Path></RunSynchronousCommand></RunSynchronous></component></settings><settings pass="oobeSystem"><component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"><UserAccounts><LocalAccounts><LocalAccount xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" wcm:action="add"><Name>AtlasTest</Name><Group>Administrators</Group></LocalAccount></LocalAccounts></UserAccounts><FirstLogonCommands><SynchronousCommand xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" wcm:action="add"><Order>1</Order><CommandLine>powershell.exe -File "%WINDIR%\AtlasISO\Setup.ps1" -FirstLogon</CommandLine></SynchronousCommand></FirstLogonCommands></component></settings></unattend>' > "$w/oneline.xml"
r=$("$ab" --first-logon "$cmd" "$w/oneline.xml" "$w/out/oneline.xml") || fail "oneline: exit $?"
[ "$r" = "changed first-logon" ] || fail "oneline: status $r"
xmlstarlet val -q -w "$w/out/oneline.xml" || fail "oneline: output is not well-formed XML"
mapfile -t f < <(fl "$w/out/oneline.xml")
[ "${#f[@]}" = 2 ] && [ "${f[0]}" = "1|$cmd" ] && [ "${f[1]}" = '2|powershell.exe -File "%WINDIR%\AtlasISO\Setup.ps1" -FirstLogon' ] || fail "oneline: FirstLogon commands: ${f[*]}"
[ "$(xmlstarlet sel -T $N -t -v '//u:LocalAccount/u:Name' -o '|' -v '//u:RunSynchronousCommand/u:Path' "$w/out/oneline.xml")" = 'AtlasTest|powershell.exe -File "%WINDIR%\AtlasISO\Setup.ps1"' ] || fail "oneline: own settings changed"

# Nothing to do -> 3; no place for the block (empty root) or two FirstLogonCommands blocks for
# one architecture -> 1 and no copy.
printf '<unattend/>\n' > "$w/plain.xml"
rc=0; "$ab" "$w/plain.xml" "$w/none.xml" 2>/dev/null || rc=$?
[ "$rc" = 3 ] && [ ! -e "$w/none.xml" ] || fail "nothing-to-do exit $rc"
rc=0; "$ab" --first-logon "$cmd" "$w/plain.xml" "$w/none.xml" 2>/dev/null || rc=$?
[ "$rc" = 1 ] && [ ! -e "$w/none.xml" ] || fail "no-place exit $rc"
awk '{print} index($0, "<FirstLogonCommands>") {print; print "</FirstLogonCommands>"}' "$in" > "$w/two.xml"
rc=0; "$ab" --first-logon "$cmd" "$w/two.xml" "$w/two-out.xml" 2>/dev/null || rc=$?
[ "$rc" = 1 ] && [ ! -e "$w/two-out.xml" ] || fail "layout-error exit $rc"

# A single-edition install image (--one-image): pe.cmd's IMG_PARAM line (as the Schneegans
# generator writes it) or Setup's MetaData picks that image when it names another; a choice
# that already matches (the name with %OS_VERSION%, or index 1) stays.
IMG='cmd.exe /c &gt;&gt;X:\pe.cmd (echo:diskpart.exe /s X:\^%LAYOUT^%.txt&amp;echo:set ^"IMG_PARAM=/Name:^"Windows ^%OS_VERSION^% Pro^"^"&amp;echo:call :print ^"Applying^")'
sed "s#<Path>cmd.exe /c &gt;&gt;X:\\\\pe.cmd (echo:@echo off)</Path>#<Path>$(printf '%s' "$IMG" | sed 's/[&#\\]/\\&/g')</Path>#" "$in" > "$w/img.xml"
grep -qF 'IMG_PARAM=/Name:^"Windows ^%OS_VERSION^% Pro^"^"' "$w/img.xml" || fail "edition: fixture not built"
r=$("$ab" --one-image "Windows 11 IoT Enterprise LTSC 2024 Evaluation" "$w/img.xml" "$w/out/img.xml" 2>/dev/null) || fail "edition: exit $?"
[ "$r" = "changed edition" ] || fail "edition: status $r"
p1=$(pe "$w/out/img.xml" | head -n1)
[ "$p1" = '1|cmd.exe /c >>X:\pe.cmd (echo:diskpart.exe /s X:\^%LAYOUT^%.txt&echo:set ^"IMG_PARAM=/Index:1^"&echo:call :print ^"Applying^")' ] || fail "edition: pe.cmd line: $p1"
rc=0; "$ab" --one-image "Windows 11 Pro" "$w/img.xml" "$w/out/img2.xml" 2>/dev/null || rc=$?
[ "$rc" = 3 ] || fail "edition: matching name (with %OS_VERSION%) exit $rc"
cat > "$w/setup.xml" <<'EOF'
<unattend xmlns="urn:schemas-microsoft-com:unattend">
	<settings pass="windowsPE">
		<component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
			<ImageInstall><OSImage><InstallFrom>
				<MetaData>
					<Key>/IMAGE/NAME</Key>
					<Value>Windows 11 Pro</Value>
				</MetaData>
			</InstallFrom></OSImage></ImageInstall>
		</component>
	</settings>
</unattend>
EOF
r=$("$ab" --one-image "Windows 11 Professional" "$w/setup.xml" "$w/out/setup.xml" 2>/dev/null) || fail "edition setup: exit $?"
[ "$r" = "changed edition" ] || fail "edition setup: status $r"
[ "$(xmlstarlet sel -T $N -t -v '//u:MetaData/u:Key' -o '=' -v '//u:MetaData/u:Value' "$w/out/setup.xml")" = "/IMAGE/INDEX=1" ] || fail "edition setup: MetaData not index 1"
rc=0; "$ab" --one-image "Windows 11 Pro" "$w/setup.xml" "$w/out/setup2.xml" 2>/dev/null || rc=$?
[ "$rc" = 3 ] || fail "edition setup: matching name exit $rc"
echo "answerfile-build: all checks passed"
