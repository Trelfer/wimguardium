# lib.sh -- shared by every WIMguardium shell script: logging, reading settings, and
# replacing served files safely. Source it after setting LOG_TAG:
#
#   LOG_TAG=winmedia
#   for WG_LIB in "${0%/*}/lib.sh" "${0%/*}/../lib.sh" /usr/local/lib/wimguardium/lib.sh; do
#     [ -f "$WG_LIB" ] && break; done; . "$WG_LIB"
#
# (In the image the scripts are in /usr/local/bin and this file in /usr/local/lib/wimguardium;
# in the repository it sits next to them.)

# ---------------------------------------------------------------- logging
# One format for every part of the container: "[tag] message", on stderr (so a function's
# output on stdout stays clean for $(...)).
log(){ echo "[${LOG_TAG:-wimguardium}] $*" >&2; }
warn(){ log "WARNING: $*"; }
die(){ log "ERROR: $*"; exit 1; }

# ---------------------------------------------------------------- settings
# setting_bool NAME DEFAULT -> true when the variable NAME is "true" (any case), else false.
setting_bool(){
  local v="${!1:-$2}"; v="${v,,}"; v="${v//[[:space:]]/}"
  [ "$v" = true ]
}
# setting_choice NAME DEFAULT ALLOWED... -> prints the variable NAME's value (lower case) if
# it is one of ALLOWED, else DEFAULT, with a warning for anything other than empty.
setting_choice(){
  local name="$1" def="$2" raw v x; shift 2
  raw="${!name:-}"; v="${raw,,}"; v="${v//[[:space:]]/}"
  [ -z "$v" ] && { printf '%s' "$def"; return; }
  for x in "$@"; do [ "$v" = "$x" ] && { printf '%s' "$v"; return; }; done
  warn "$name='$raw' is not one of: $*; using $def"
  printf '%s' "$def"
}

# ---------------------------------------------------------------- files
# put SRC DEST -> DEST becomes a copy of SRC, swapped in whole and only when they differ
# (a device reading DEST never sees a half-written file). Fails only if it can't write.
put(){
  mkdir -p "$(dirname "$2")"
  cmp -s "$1" "$2" 2>/dev/null && return 0
  cp "$1" "$2.new" && mv -f "$2.new" "$2"
}
# write_atomic FILE -> FILE gets the content on stdin, swapped in whole.
write_atomic(){ local t="$1.tmp.$$"; cat > "$t" && mv -f "$t" "$1"; }
# same SRC DEST -> true when DEST exists with the same content as SRC.
same(){ cmp -s "$1" "$2" 2>/dev/null; }
# answer_sha FILE: an answer file's SHA-256 with CRs and a byte-order mark removed (a Windows
# checkout or editor may change them), to recognise a project's stock answer file.
answer_sha(){ sed '1s/^\xEF\xBB\xBF//' "$1" | tr -d '\r' | sha256sum | cut -d' ' -f1; }
# answer_pick DIR -> the answer file in DIR: autounattend.xml, else the only .xml there.
# Fails when there is none, and returns 2 when there are several and none is autounattend.xml.
answer_pick(){
  local xmls
  [ -f "$1/autounattend.xml" ] && { printf '%s' "$1/autounattend.xml"; return 0; }
  mapfile -t xmls < <(find "$1" -maxdepth 1 -type f -iname '*.xml' 2>/dev/null | sort)
  [ ${#xmls[@]} -eq 1 ] && { printf '%s' "${xmls[0]}"; return 0; }
  [ ${#xmls[@]} -gt 1 ] && return 2
  return 1
}
# schneegans_link FILE -> the link the Schneegans generator writes as its answer file's first
# comment (your selections, the same as its "Bookmark selection" link). Fails when the first
# comment is anything else. The link holds the local admin password: never log it.
schneegans_link(){
  local c; c=$(xmlstarlet sel -T -t -v '(//comment())[1]' "$1" 2>/dev/null) || return 1
  c="${c#"${c%%[![:space:]]*}"}"; c="${c%"${c##*[![:space:]]}"}"
  [[ "$c" =~ ^https://(www\.)?schneegans\.de/windows/unattend-generator/[^?[:space:]]*\?[^[:space:]]+$ ]] || return 1
  printf '%s' "$c"
}
# winhance_made FILE -> FILE is an answer file Winhance made, with the settings it was made from
# inside it (its urn:winhance:unattend Extensions, holding Generator and Config): Winhance's own
# generator can make it again from them.
winhance_made(){
  [ "$(xmlstarlet sel -N w=urn:winhance:unattend -t -v 'count(/*/w:Extensions[w:Generator][w:Config])' "$1" 2>/dev/null)" = 1 ]
}
# swap_dir NEW DEST -> the directory NEW replaces DEST in one step (the old one is removed).
swap_dir(){
  rm -rf "$2.old"
  [ -e "$2" ] && mv "$2" "$2.old"
  mv "$1" "$2" && rm -rf "$2.old"
}
# tree_listing DIR -> one line per file (path, size, time): a cheap fingerprint of a folder.
tree_listing(){ ( cd "$1" 2>/dev/null && find -L . -type f -printf '%p %s %T@\n' | sort ); }
