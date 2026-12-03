#!/usr/bin/env bash
set -euo pipefail
# AS technology installer. Fixed release + embedded SHA256; never executes a downloaded error page.
version='1.1.0'
expected='2ac6b5f9c7bf028e3e35424f67f8fdd29dcb63fcb7a8402c529576d159f409eb'
asset="AS-technology-${version}-customer.zip"
url="https://github.com/slemanalagha22/as-technology-downloads/releases/download/v${version}/${asset}"
target=/opt/as-technology
verify_only=false
if [[ "${1:-}" == --verify-only && $# -eq 1 ]]; then
  verify_only=true
elif [[ $# -ne 0 ]]; then
  echo 'Usage: sudo bash install-as.sh  (or bash install-as.sh --verify-only)' >&2
  exit 1
fi
if ! $verify_only; then
  if [[ $EUID -ne 0 ]]; then echo 'Run: sudo bash install-as.sh' >&2; exit 1; fi
  source /etc/os-release
  if [[ "$ID" != ubuntu || "$VERSION_ID" != 24.04 ]]; then
    echo 'This installer requires Ubuntu Server 24.04.' >&2; exit 1
  fi
  if [[ -e "$target" || -L "$target" ]]; then
    echo "Existing path preserved: $target. For an installed system use deploy/control.py up." >&2
    exit 1
  fi
  if ! command -v python3 >/dev/null; then
    apt-get update
    apt-get install -y python3
  fi
fi
command -v curl >/dev/null
command -v python3 >/dev/null
command -v sha256sum >/dev/null
temporary="$(mktemp -d /tmp/as-technology-install.XXXXXXXX)"
cleanup() { case "$temporary" in /tmp/as-technology-install.*) rm -rf -- "$temporary" ;; esac; }
trap cleanup EXIT
echo "Downloading AS technology ${version}..."
curl --fail --show-error --location --proto '=https' --tlsv1.2 --retry 3 --connect-timeout 15 --max-time 300 --max-filesize 52428800 "$url" -o "$temporary/$asset"
printf '%s  %s\n' "$expected" "$temporary/$asset" | sha256sum --check --status
python3 - "$temporary/$asset" "$temporary/runtime" <<'PY'
import json, hashlib, sys, zipfile
from pathlib import Path, PurePosixPath
archive, destination = Path(sys.argv[1]), Path(sys.argv[2])
with zipfile.ZipFile(archive) as z:
    names = z.namelist()
    if len(names) != len(set(names)) or sum(i.file_size for i in z.infolist()) > 100 * 1024 * 1024:
        raise SystemExit('Invalid or oversized package')
    for i in z.infolist():
        p = PurePosixPath(i.filename)
        if (p.is_absolute() or '..' in p.parts or '\\' in i.filename or
            ((i.external_attr >> 16) & 0o170000) == 0o120000 or
            not (i.filename == 'RUNTIME-MANIFEST.json' or p.parts[0] == 'platform')):
            raise SystemExit('Unsafe archive entry')
    manifest = json.loads(z.read('RUNTIME-MANIFEST.json'))
    if set(manifest['sha256']) != set(names) - {'RUNTIME-MANIFEST.json'}:
        raise SystemExit('Incomplete manifest')
    for name, digest in manifest['sha256'].items():
        if hashlib.sha256(z.read(name)).hexdigest() != digest:
            raise SystemExit('Invalid package content')
    z.extractall(destination)
print('Archive checksum and every packaged file verified.')
PY
if $verify_only; then exit 0; fi
mv -T --no-clobber "$temporary/runtime" "$target"
if [[ -d "$temporary/runtime" ]]; then echo 'Destination appeared during download; stopped safely.' >&2; exit 1; fi
chmod 750 "$target"
echo "Installing in $target/platform. Keep the setup code shown by the installer."
bash "$target/platform/install.sh"
