#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Fetch the small .srs rule-sets HomeProxy's built-in bypass_mainland_china
# mode uses. They are installed as the remote rule-sets' initial_path so
# sing-box can start even when the proxy or network is unavailable; the
# remote URL stays configured and is refreshed in the background.
#
# Usage: Scripts/fetch-homeproxy-rulesets.sh <dest-dir>

set -euo pipefail

DEST=${1:?usage: $0 <dest-dir>}

IPCIDR_COMMIT=fa617e6d87c1bf39474ca9b61b2acdef4177c9b9
GEOSITE_COMMIT=45ab59b8a78a02ed219771d6180598a0b8059bfe

sha256_file() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{print $1}'
	else
		shasum -a 256 "$1" | awk '{print $1}'
	fi
}

fetch_one() {
	local name=$1 repo=$2 commit=$3 src=$4 want=$5
	local out="$DEST/$name.srs"
	local tmp="$out.tmp.$$"
	local url

	if [ -f "$out" ] && [ "$(sha256_file "$out")" = "$want" ]; then
		echo "homeproxy ruleset: $name.srs already present"
		return 0
	fi

	for url in \
		"https://fastly.jsdelivr.net/gh/$repo@$commit/$src" \
		"https://cdn.jsdelivr.net/gh/$repo@$commit/$src" \
		"https://raw.githubusercontent.com/$repo/$commit/$src"; do
		rm -f "$tmp" 2>/dev/null || true
		if curl -fsSL --connect-timeout 10 --max-time 90 "$url" -o "$tmp" &&
			[ -s "$tmp" ] && [ "$(sha256_file "$tmp")" = "$want" ]; then
			mv -f "$tmp" "$out"
			echo "homeproxy ruleset: $name.srs ($(wc -c < "$out" | tr -d ' ') bytes)"
			return 0
		fi
	done
	rm -f "$tmp" 2>/dev/null || true
	echo "!! fetch-homeproxy-rulesets: failed to fetch $name.srs ($src)" >&2
	return 1
}

mkdir -p "$DEST"

fetch_one geoip-cn 1715173329/IPCIDR-CHINA "$IPCIDR_COMMIT" cn.srs \
	534dff9eef98506210eeeb75b057c300eee79659e97529c9b408bb20a522e8de
fetch_one geosite-cn 1715173329/sing-geosite "$GEOSITE_COMMIT" geosite-geolocation-cn.srs \
	d323315f566708de0d0d24af616244fde99f5d036ea882e1f7dad2a665049aab
fetch_one geosite-noncn 1715173329/sing-geosite "$GEOSITE_COMMIT" 'geosite-geolocation-!cn.srs' \
	c486e92f39ae206b93ede2e4d9e7d7079c1e69f54a8206f360172b7b15ef1745
