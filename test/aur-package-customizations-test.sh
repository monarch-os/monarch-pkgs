#!/usr/bin/env bash
set -euo pipefail

ROOT=$(realpath "${BASH_SOURCE[0]%/*}/..")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/aur-customizations-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/repo/bin" "$tmp/repo/pkgbuilds" "$tmp/upstream"
cp "$ROOT/bin/sync-aur" "$tmp/repo/bin/"
cp -a "$ROOT/helpers" "$tmp/repo/"

for package in onlyoffice-bin voxtype-bin; do
  cp -a "$ROOT/pkgbuilds/$package" "$tmp/repo/pkgbuilds/"
  mkdir "$tmp/upstream/$package"
  cp "$ROOT/pkgbuilds/$package/PKGBUILD" "$tmp/upstream/$package/"
  sed -i 's/^pkgrel=.*/pkgrel=1/' "$tmp/upstream/$package/PKGBUILD"
done
jq '.pkgrel = {offset: 1, suffix: 1}' \
  "$tmp/repo/pkgbuilds/onlyoffice-bin/.monarch/package.json" > "$tmp/onlyoffice-metadata"
mv "$tmp/onlyoffice-metadata" "$tmp/repo/pkgbuilds/onlyoffice-bin/.monarch/package.json"
sed -i 's/^pkgrel=.*/pkgrel=2.1/' "$tmp/repo/pkgbuilds/onlyoffice-bin/PKGBUILD"
cp "$ROOT/pkgbuilds/voxtype-bin/voxtype-bin.install" "$tmp/upstream/voxtype-bin/"
patch -R -p1 --batch --fuzz=0 -d "$tmp/upstream/voxtype-bin" \
  < "$ROOT/pkgbuilds/voxtype-bin/.monarch/patches/0001-propagate-backend-install-failures.patch"

git() {
  if [[ $1 == clone ]]; then
    cp -a "$UPSTREAM_ROOT/${3}" "$3"
  elif [[ $1 == -C && $3 == rev-parse && $4 == HEAD ]]; then
    printf '%040d\n' 1
  else
    echo "Unexpected git invocation: $*" >&2
    return 1
  fi
}
export -f git
export UPSTREAM_ROOT="$tmp/upstream"

version() {
  bash -c 'source "$1"; printf "%s-%s\n" "$pkgver" "$pkgrel"' _ "$1"
}
pkgver() {
  bash -c 'source "$1"; printf "%s\n" "$pkgver"' _ "$1"
}
assert_version() {
  local actual
  actual=$(version "$tmp/repo/pkgbuilds/$1/PKGBUILD")
  [[ $actual == "$2" ]] || { echo "FAIL: $1 version $actual != $2" >&2; exit 1; }
}

onlyoffice_pkgver=$(pkgver "$tmp/upstream/onlyoffice-bin/PKGBUILD")
for attempt in 1 2; do
  bash "$tmp/repo/bin/sync-aur" onlyoffice-bin voxtype-bin
  assert_version onlyoffice-bin "${onlyoffice_pkgver}-2.1"
  assert_version voxtype-bin "$(version "$tmp/upstream/voxtype-bin/PKGBUILD").1"
  cmp "$ROOT/pkgbuilds/voxtype-bin/voxtype-bin.install" \
    "$tmp/repo/pkgbuilds/voxtype-bin/voxtype-bin.install"
  echo "PASS: sync $attempt retains package releases and Voxtype failure guards"
done

next_voxtype_pkgver="$(pkgver "$tmp/upstream/voxtype-bin/PKGBUILD").1"
sed -i "s/^pkgver=.*/pkgver=$next_voxtype_pkgver/" "$tmp/upstream/voxtype-bin/PKGBUILD"
bash "$tmp/repo/bin/sync-aur" voxtype-bin
assert_version voxtype-bin "${next_voxtype_pkgver}-1.1"
cmp "$ROOT/pkgbuilds/voxtype-bin/voxtype-bin.install" \
  "$tmp/repo/pkgbuilds/voxtype-bin/voxtype-bin.install"
echo "PASS: a new Voxtype version retains the local release suffix and failure guards"

if jq -e 'has("pkgrel")' "$ROOT/pkgbuilds/onlyoffice-bin/.monarch/package.json" > /dev/null; then
  [[ $(vercmp "$(version "$ROOT/pkgbuilds/onlyoffice-bin/PKGBUILD")" "${onlyoffice_pkgver}-2") -gt 0 ]]
  echo "PASS: OnlyOffice release is newer than the published collision fix"
fi

sed -i 's/^pkgrel=.*/pkgrel=2/' "$tmp/upstream/onlyoffice-bin/PKGBUILD"
bash "$tmp/repo/bin/sync-aur" onlyoffice-bin
assert_version onlyoffice-bin "${onlyoffice_pkgver}-3.1"
echo "PASS: upstream release increments retain the local offset"

next_onlyoffice_pkgver="${onlyoffice_pkgver}.1"
sed -i -e "s/^pkgver=.*/pkgver=$next_onlyoffice_pkgver/" -e 's/^pkgrel=.*/pkgrel=1/' \
  "$tmp/upstream/onlyoffice-bin/PKGBUILD"
bash "$tmp/repo/bin/sync-aur" onlyoffice-bin
assert_version onlyoffice-bin "${next_onlyoffice_pkgver}-1"
jq -e 'has("pkgrel") | not' "$tmp/repo/pkgbuilds/onlyoffice-bin/.monarch/package.json" > /dev/null
echo "PASS: a new upstream version clears the obsolete OnlyOffice release override"
