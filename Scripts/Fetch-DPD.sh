#!/bin/sh
# Fetch the DPD dataplane sources from kwrum1/dpd-fw's `arm` branch.
#
# The firmware repository deliberately keeps no copy of dpdctl.c, dpdfwd.c or
# the helper scripts: a second copy drifts (it shipped a pre-ABI-22 dpdctl once)
# and it makes CI a source repository. dpd-fw publishes the package-shaped tree
# on `arm`; this script copies it into the two package directories before the
# build.
#
# The legacy TC/eBPF packaging in this repository matches the last `arm`
# snapshot before dpd-fw switched to the kmod-based packaging (2026-12-06).
# Pin that commit by default so a moving branch cannot break Verify drift or
# silently change the dataplane. A future kmod migration must update the
# package Makefiles first, then override DPD_REF to a newer commit.
set -eu

REF="${DPD_REF:-c81b416db40bfd9704d077044e6157a8fc98a219}"
REPO="${DPD_REPO:-https://github.com/kwrum1/dpd-fw.git}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if ! git clone --quiet --depth 1 --branch "$REF" "$REPO" "$TMP/dpd" 2>/dev/null; then
	rm -rf "$TMP/dpd"
	mkdir -p "$TMP/dpd"
	git -C "$TMP/dpd" init -q
	git -C "$TMP/dpd" remote add origin "$REPO"
	if git -C "$TMP/dpd" fetch -q --depth 1 origin "$REF"; then
		git -C "$TMP/dpd" checkout -q --detach FETCH_HEAD
	else
		git -C "$TMP/dpd" fetch -q origin
		git -C "$TMP/dpd" checkout -q --detach "$REF"
	fi
fi
REV=$(git -C "$TMP/dpd" rev-parse HEAD)

for pkg in router-dataplane dpdfwd; do
	rm -rf "$ROOT/ebpf/$pkg/src" "$ROOT/ebpf/$pkg/files"
	mkdir -p "$ROOT/ebpf/$pkg"
	cp -a "$TMP/dpd/packaging/$pkg/src" "$ROOT/ebpf/$pkg/"
	cp -a "$TMP/dpd/packaging/$pkg/files" "$ROOT/ebpf/$pkg/"
done

echo "fetch-dpd: $REPO $REF @ $REV"
