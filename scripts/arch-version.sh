#!/usr/bin/env bash
# Prints "<pkgver> <pkgrel>" of strongswan as currently shipped in Arch's
# stable repos (core/extra, x86_64).  Fails loudly on anything unexpected.
#
# Source of truth is the pacman sync database on Arch mirrors (what `pacman -Si`
# reads).  Mirrors are meant for automated clients; archlinux.org's website
# sits behind bot protection and answers 403 to GitHub-hosted runners, so it is
# only used as a last-resort fallback.
set -euo pipefail

PKG="${1:-strongswan}"
UA="strongswan-fortigate-arch (+https://github.com/effgarces/strongswan-fortigate-arch)"
MIRRORS=(
  ${ARCH_MIRROR:-}
  https://geo.mirror.pkgbuild.com
  https://mirror.rackspace.com/archlinux
  https://mirrors.kernel.org/archlinux
  https://europe.mirror.pkgbuild.com
)
REPOS=(extra core)
VER_RE='^[0-9][0-9A-Za-z._+~]*[[:space:]]+[0-9]+(\.[0-9]+)?$'
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# Reads one sync db (gzip/xz tar) and prints "<ver> <rel>" for $PKG.
# Prints nothing if the package is not in that db.
from_db() {
  python3 -I - "$1" "$PKG" <<'PY'
import sys, tarfile
db, want = sys.argv[1], sys.argv[2]
try:
    tf = tarfile.open(db, "r:*")
except Exception:
    sys.exit(0)
with tf:
    for m in tf:
        if not m.name.endswith("/desc"):
            continue
        f = tf.extractfile(m)
        if f is None:
            continue
        fields, key = {}, None
        for ln in f.read().decode("utf-8", "replace").split("\n"):
            if ln.startswith("%") and ln.endswith("%"):
                key = ln.strip("%")
                fields[key] = []
            elif ln and key:
                fields[key].append(ln)
        if fields.get("NAME", [None])[0] == want and fields.get("VERSION"):
            ver = fields["VERSION"][0].split(":", 1)[-1]   # drop epoch
            pkgver, _, pkgrel = ver.rpartition("-")
            print(pkgver, pkgrel)
            sys.exit(0)
PY
}

out=""
# 1) pacman sync databases from a mirror
for mirror in "${MIRRORS[@]}"; do
  for repo in "${REPOS[@]}"; do
    db="$tmp/$repo.db"
    if curl -fsSL --retry 2 --retry-delay 2 -m 90 -A "$UA" \
         -o "$db" "$mirror/$repo/os/x86_64/$repo.db" 2>/dev/null; then
      out="$(from_db "$db" || true)"
      if grep -Eq "$VER_RE" <<<"$out"; then break 2; fi
    fi
  done
  out=""
done

# 2) last resort: archlinux.org package JSON (often 403 for CI runners)
if ! grep -Eq "$VER_RE" <<<"$out"; then
  out="$(curl -fsSL --retry 2 -m 30 -A "$UA" \
          "https://archlinux.org/packages/extra/x86_64/$PKG/json/" 2>/dev/null \
        | jq -r '[.pkgver, .pkgrel] | @tsv' 2>/dev/null | tr '\t' ' ' || true)"
fi

if ! grep -Eq "$VER_RE" <<<"$out"; then
  echo "arch-version: could not determine Arch's $PKG version from any mirror or archlinux.org (got: '$out')" >&2
  exit 1
fi
echo "$out"
