#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Migrate HomeProxy's sing-box client generator off the legacy remote
# rule-set `download_detour` option and pin local initial rule-sets.
#
# sing-box 1.14.0 deprecates `download_detour` and warns on every start:
#   legacy `download_detour` remote rule-set option is deprecated in sing-box
#   1.14.0 and will be removed in sing-box 1.16.0.
# The replacement is the per-rule-set `http_client` object:
#   "http_client": { "detour": "main-out" }
#
# sing-box fetches remote rule-sets synchronously during startup when the
# cache (stored in /var/run/homeproxy, a tmpfs) is empty, and exits with a
# FATAL error if the fetch fails. The built-in bypass_mainland_china rule-sets
# are therefore given an `initial_path` under /etc/homeproxy/ruleset (installed
# by Scripts/fetch-homeproxy-rulesets.sh). The remote URL remains configured,
# so sing-box updates the rule-sets in the background once the proxy is up.
#
# The built-in bypass_mainland_china DNS rules also still use the 1.14
# deprecated `strategy` DNS action option and the legacy `geoip-cn` address
# filter. On 1.14+ they are migrated to `evaluate` + `match_response` +
# `respond`; per-rule strategy has no 1.14 replacement and is dropped in favour
# of the global dns.strategy (the old `prefer_ipv6` override did not affect
# client A/AAAA answers anyway).
#
# Both `http_client` and `initial_path` only exist in sing-box 1.14+; older
# feeds (ImmortalWrt v25.12.2 ships sing-box 1.12.25) must keep the legacy
# `download_detour` field and are left untouched.
#
# Usage: Scripts/patch-homeproxy-singbox.sh <homeproxy package dir> <sing-box version>

set -euo pipefail

PKG_DIR=${1:?usage: $0 <homeproxy package dir>}
SB_VERSION=${2:?usage: $0 <homeproxy package dir> <sing-box version>}
GEN="$PKG_DIR/root/etc/homeproxy/scripts/generate_client.uc"
[ -f "$GEN" ] || {
	echo "!! patch-homeproxy-singbox: missing $GEN" >&2
	exit 1
}

python3 - "$GEN" "$SB_VERSION" <<'PY'
import re
import sys

path = sys.argv[1]
version = sys.argv[2]
with open(path, encoding="utf-8") as f:
    text = f.read()

m = re.match(r"^(\d+)\.(\d+)", version)
modern = bool(m and (int(m.group(1)) > 1 or (int(m.group(1)) == 1 and int(m.group(2)) >= 14)))
if not modern:
    if "http_client" in text or "initial_path" in text:
        raise SystemExit(
            "homeproxy: sing-box %s predates 1.14 but generate_client.uc already "
            "uses http_client/initial_path" % version
        )
    if "download_detour" not in text:
        raise SystemExit(
            "homeproxy: sing-box %s needs legacy download_detour, but "
            "generate_client.uc has none" % version
        )
    print("homeproxy: sing-box %s (<1.14): keeping legacy download_detour" % version)
    raise SystemExit(0)

main_old = "\t\t\tdownload_detour: 'main-out'\n"
main_new = "\t\t\thttp_client: { detour: 'main-out' }\n"

custom_old = """\t\tpush(config.route.rule_set, {
\t\t\ttype: cfg.type,
\t\t\ttag: 'cfg-' + cfg['.name'] + '-rule',
\t\t\tformat: cfg.format,
\t\t\tpath: cfg.path,
\t\t\turl: cfg.url,
\t\t\tdownload_detour: get_outbound(cfg.outbound),
\t\t\tupdate_interval: cfg.update_interval
\t\t});
"""

custom_new = """\t\tlet rule_set_outbound = get_outbound(cfg.outbound);
\t\tlet rule_set_http_client = null;

\t\tif (cfg.type === 'remote' && !isEmpty(rule_set_outbound))
\t\t\trule_set_http_client = { detour: rule_set_outbound };

\t\tpush(config.route.rule_set, {
\t\t\ttype: cfg.type,
\t\t\ttag: 'cfg-' + cfg['.name'] + '-rule',
\t\t\tformat: cfg.format,
\t\t\tpath: cfg.path,
\t\t\turl: cfg.url,
\t\t\thttp_client: rule_set_http_client,
\t\t\tupdate_interval: cfg.update_interval
\t\t});
"""

if "download_detour" in text:
    if text.count(main_old) != 3:
        raise SystemExit(
            "homeproxy: expected 3 bypass_mainland_china download_detour anchors, found %d"
            % text.count(main_old)
        )
    if custom_old not in text:
        raise SystemExit("homeproxy: custom rule-set download_detour block not found")

    text = text.replace(main_old, main_new)
    text = text.replace(custom_old, custom_new, 1)

    if "download_detour" in text:
        raise SystemExit("homeproxy: download_detour still present after migration")
elif "http_client" not in text:
    raise SystemExit(
        "homeproxy: neither download_detour nor http_client found in generate_client.uc"
    )

if text.count(main_new) != 3 or custom_new not in text:
    raise SystemExit("homeproxy: migrated http_client anchors not found after patch")

builtin_rule_sets = [
    ("geoip-cn", "https://fastly.jsdelivr.net/gh/1715173329/IPCIDR-CHINA@rule-set/cn.srs"),
    ("geosite-cn", "https://fastly.jsdelivr.net/gh/1715173329/sing-geosite@rule-set-unstable/geosite-geolocation-cn.srs"),
    ("geosite-noncn", "https://fastly.jsdelivr.net/gh/1715173329/sing-geosite@rule-set-unstable/geosite-geolocation-!cn.srs"),
]
for tag, url in builtin_rule_sets:
    old = "\t\t\turl: '%s',\n\t\t\thttp_client: { detour: 'main-out' }\n" % url
    new = (
        "\t\t\turl: '%s',\n"
        "\t\t\tinitial_path: '/etc/homeproxy/ruleset/%s.srs',\n"
        "\t\t\thttp_client: { detour: 'main-out' }\n" % (url, tag)
    )
    if new in text:
        continue
    if old not in text:
        raise SystemExit("homeproxy: missing built-in remote rule-set anchor for " + tag)
    text = text.replace(old, new, 1)

if text.count("initial_path: '/etc/homeproxy/ruleset/") != 3:
    raise SystemExit("homeproxy: expected 3 initial_path entries in generate_client.uc")

# Migrate the built-in bypass_mainland_china DNS rules off the 1.14 deprecated
# DNS action `strategy` and legacy address filter fields.
dns_old = """\t\tpush(config.dns.rules, {
\t\t\trule_set: 'geosite-cn',
\t\t\taction: 'route',
\t\t\tserver: 'china-dns',
\t\t\tstrategy: 'prefer_ipv6'
\t\t});
\t\tpush(config.dns.rules, {
\t\t\ttype: 'logical',
\t\t\tmode: 'and',
\t\t\trules: [
\t\t\t\t{
\t\t\t\t\trule_set: 'geosite-noncn',
\t\t\t\t\tinvert: true
\t\t\t\t},
\t\t\t\t{
\t\t\t\t\trule_set: 'geoip-cn'
\t\t\t\t}
\t\t\t],
\t\t\taction: 'route',
\t\t\tserver: 'china-dns',
\t\t\tstrategy: 'prefer_ipv6'
\t\t});
"""

dns_new = """\t\tpush(config.dns.rules, {
\t\t\trule_set: 'geosite-cn',
\t\t\taction: 'route',
\t\t\tserver: 'china-dns'
\t\t});
\t\tpush(config.dns.rules, {
\t\t\ttype: 'logical',
\t\t\tmode: 'and',
\t\t\trules: [
\t\t\t\t{
\t\t\t\t\trule_set: 'geosite-noncn',
\t\t\t\t\tinvert: true
\t\t\t\t},
\t\t\t\t{
\t\t\t\t\tquery_type: [1, 28, 65]
\t\t\t\t}
\t\t\t],
\t\t\taction: 'evaluate',
\t\t\tserver: 'china-dns'
\t\t});
\t\tpush(config.dns.rules, {
\t\t\tmatch_response: true,
\t\t\trule_set: 'geoip-cn',
\t\t\taction: 'respond'
\t\t});
"""

if dns_new not in text:
    if dns_old not in text:
        raise SystemExit("homeproxy: bypass_mainland_china DNS rules block not found")
    text = text.replace(dns_old, dns_new, 1)

if dns_old in text:
    raise SystemExit("homeproxy: deprecated bypass DNS rules are still present")
if "query_type: [1, 28, 65]" not in text or "match_response: true" not in text:
    raise SystemExit("homeproxy: migrated bypass DNS rules not found after patch")

with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("homeproxy: remote rule-sets + bypass DNS rules migrated for sing-box 1.14+")
PY

if bash "$(cd "$(dirname "$0")" && pwd)/singbox-version.sh" --modern "$SB_VERSION"; then
	if grep -rn 'download_detour:' "$PKG_DIR/root" >/dev/null 2>&1; then
		echo "!! patch-homeproxy-singbox: legacy download_detour remains:" >&2
		grep -rn 'download_detour:' "$PKG_DIR/root" >&2
		exit 1
	fi
fi
