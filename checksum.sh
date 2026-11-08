#!/bin/sh
# EVY guard: prints the guard's version and checksum, as EVY Desktop's About shows them. The checksum is the SHA-256
# of the SHA-256 lines of the files EVY runs, in this order, so one changed byte in any of them changes it.
cd "$(dirname -- "$0")" || exit 1
files="VERSION pre-tool-use.sh bin/rm bin/unlink fence-profile.sh snapshot.sh"
if command -v shasum >/dev/null 2>&1; then
  sum() { shasum -a 256 "$@"; }
else
  sum() { sha256sum "$@"; }
fi
# shellcheck disable=SC2086
printf 'evy-guard %s\n%s\n' "$(cat VERSION)" "$(sum $files | sum | cut -d' ' -f1)"
