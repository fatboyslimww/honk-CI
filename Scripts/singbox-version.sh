#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Detect the sing-box package version built by an OpenWrt tree, and check
# whether it supports the 1.14+ remote rule-set options (`http_client`,
# `initial_path`).
#
# Usage:
#   Scripts/singbox-version.sh <openwrt tree>       print PKG_VERSION
#   Scripts/singbox-version.sh --modern <version>   exit 0 when >= 1.14

set -euo pipefail

if [ "${1:-}" = "--modern" ]; then
	version=${2:?usage: $0 --modern <version>}
	major=${version%%.*}
	rest=${version#*.}
	minor=${rest%%.*}
	case "$major" in ''|*[!0-9]*) exit 1 ;; esac
	case "$minor" in ''|*[!0-9]*) exit 1 ;; esac
	if [ "$major" -gt 1 ] || { [ "$major" -eq 1 ] && [ "$minor" -ge 14 ]; }; then
		exit 0
	fi
	exit 1
fi

TREE=${1:?usage: $0 <openwrt tree>}
for mk in \
	"$TREE/feeds/packages/net/sing-box/Makefile" \
	"$TREE/package/feeds/packages/sing-box/Makefile" \
	"$TREE/package/sing-box/Makefile"; do
	[ -f "$mk" ] || continue
	version=$(sed -n 's/^PKG_VERSION:=//p' "$mk" | head -n1)
	if [ -n "$version" ]; then
		printf '%s\n' "$version"
		exit 0
	fi
done

echo "!! singbox-version: sing-box Makefile not found under $TREE" >&2
exit 1
