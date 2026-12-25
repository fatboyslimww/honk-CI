#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Make HomeProxy startup resilient:
#   1. Mount /etc/homeproxy/ruleset/ into the sing-box ujail (when present)
#      so the local initial_path rule-sets are readable.
#   2. Defer DNSMasq/TPROXY/firewall activation from start_service() to
#      service_started(), after sing-box has stayed running for a short settle
#      window. Previously a FATAL startup failure (for example a failed remote
#      rule-set download) left DNS and TCP redirect rules active while
#      sing-box was dead, blackholing the router.
#
# Usage: Scripts/patch-homeproxy-init.sh <homeproxy package dir>

set -euo pipefail

PKG_DIR=${1:?usage: $0 <homeproxy package dir>}
INIT="$PKG_DIR/root/etc/init.d/homeproxy"
[ -f "$INIT" ] || {
	echo "!! patch-homeproxy-init: missing $INIT" >&2
	exit 1
}

python3 - "$INIT" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    text = f.read()

mount_line = '\t\t\t[ -d "$HP_DIR/ruleset" ] && procd_add_jail_mount "$HP_DIR/ruleset/"\n'
if (
    mount_line in text
    and "homeproxy_running() {" in text
    and "homeproxy_network_down() {" in text
    and "homeproxy_network_up() {" in text
    and "service_started() {" in text
):
    print("homeproxy init: startup readiness gate already applied")
    raise SystemExit(0)

# 1. Mount /etc/homeproxy/ruleset/ into the client ujail.
if mount_line not in text:
    jail_old = (
        '\t\t\tprocd_add_jail_mount_rw "$RUN_DIR/sing-box-c.log"\n'
        '\t\t\t[ "$routing_mode" != "bypass_mainland_china" ] || procd_add_jail_mount_rw "$RUN_DIR/cache.db"\n'
        '\t\t\tprocd_add_jail_mount "$HP_DIR/certs/"\n'
    )
    if jail_old not in text:
        raise SystemExit("homeproxy init: client ujail mount anchor not found")
    text = text.replace(jail_old, jail_old + mount_line, 1)

# 2. Move DNSMasq/routing setup out of start_service().
start_marker = "\t\t# DNSMasq rules\n"
end_marker = "\t\t# sing-box (client)\n"
try:
    start = text.index(start_marker)
    end = text.index(end_marker, start)
except ValueError:
    raise SystemExit("homeproxy init: start_service DNS/route blocks not found")

moved = text[start:end]
if "# Setup routing table" not in moved or "\t\tesac\n" not in moved:
    raise SystemExit("homeproxy init: unexpected DNS/route block contents")

# sing-box has already created the TUN device by the time network_up runs.
tun_old = (
    '\t\t\tip tuntap add mode tun user root name "$tun_name"\n'
    '\t\t\tsleep 1s\n'
    '\t\t\tip link set "$tun_name" up\n'
)
tun_new = (
    '\t\t\tip link show "$tun_name" >"/dev/null" 2>&1 ||\n'
    '\t\t\t\tip tuntap add mode tun user root name "$tun_name"\n'
    '\t\t\tip link set "$tun_name" up\n'
)
if tun_old not in moved:
    raise SystemExit("homeproxy init: TUN setup block not found")
moved = moved.replace(tun_old, tun_new, 1)

text = text[:start] + text[end:]

# 3. Keep the fw4 includes empty until service_started() confirms sing-box is up.
tail_old = (
    '\t# Setup firewall\n'
    '\tucode "$HP_DIR/scripts/firewall_pre.uc"\n'
    '\t[ "$outbound_node" = "nil" ] || utpl -S "$HP_DIR/scripts/firewall_post.ut" > "$RUN_DIR/fw4_post.nft"\n'
    '\tfw4 reload >"/dev/null" 2>&1\n'
    '\n'
    '\tlog "sing-box $(sing-box version -n) started."\n'
)
tail_new = (
    '\t# Keep the firewall includes empty until service_started() confirms that\n'
    '\t# sing-box stayed up. Activating DNS/TPROXY hijack before the process is\n'
    '\t# known healthy would blackhole DNS and TCP when sing-box exits at startup.\n'
    '\tmkdir -p "$RUN_DIR"\n'
    '\t: > "$RUN_DIR/fw4_forward.nft"\n'
    '\t: > "$RUN_DIR/fw4_input.nft"\n'
    '\t: > "$RUN_DIR/fw4_post.nft"\n'
)
if tail_old not in text:
    raise SystemExit("homeproxy init: start_service firewall tail not found")
text = text.replace(tail_old, tail_new, 1)

# 4. Reuse the stop_service() teardown block for service_started() failures.
stop_pos = text.index("stop_service() {\n")
rm_marker = '\trm -f "$RUN_DIR/sing-box-c.json"'
rm_pos = text.index(rm_marker, stop_pos)
fw_marker = '\t# Setup firewall\n'
fw_start = text.index(fw_marker, stop_pos)
if fw_start >= rm_pos:
    raise SystemExit("homeproxy init: unexpected stop_service layout")

cleanup = text[fw_start:rm_pos]
if "homeproxy_dstnat_redir" not in cleanup or "dnsmasq-homeproxy.conf" not in cleanup:
    raise SystemExit("homeproxy init: unexpected stop_service cleanup contents")
cleanup = cleanup.replace('\t# Setup firewall\n\t# Load config\n', '\t# Load config\n', 1)
cleanup = cleanup.replace(
    '\techo 2>"/dev/null" > "$RUN_DIR/fw4_forward.nft"\n'
    '\techo 2>"/dev/null" > "$RUN_DIR/fw4_input.nft"\n'
    '\techo 2>"/dev/null" > "$RUN_DIR/fw4_post.nft"\n',
    '\tmkdir -p "$RUN_DIR"\n'
    '\t: > "$RUN_DIR/fw4_forward.nft"\n'
    '\t: > "$RUN_DIR/fw4_input.nft"\n'
    '\t: > "$RUN_DIR/fw4_post.nft"\n',
    1,
)
text = text[:fw_start] + '\thomeproxy_network_down\n\n' + text[rm_pos:]

# 5. Insert readiness gating and the shared network up/down helpers.
new_funcs = '''homeproxy_running() {
\tlocal client_wanted=$1 server_wanted=$2
\t[ "$client_wanted" = "0" ] || service_running "sing-box-c" || return 1
\t[ "$server_wanted" = "0" ] || service_running "sing-box-s" || return 1
\treturn 0
}

homeproxy_network_down() {
\t# Tear down routing rules, nftables hijack and DNSMasq redirect.
''' + cleanup + '''}

homeproxy_network_up() {
\tconfig_load "$CONF"
\tlocal routing_mode proxy_mode outbound_node
\tconfig_get routing_mode "config" "routing_mode" "bypass_mainland_china"
\tconfig_get proxy_mode "config" "proxy_mode" "redirect_tproxy"
\tif [ "$routing_mode" != "custom" ]; then
\t\tconfig_get outbound_node "config" "main_node" "nil"
\telse
\t\tconfig_get outbound_node "routing" "default_outbound" "nil"
\tfi

\tif [ "$outbound_node" != "nil" ]; then
''' + moved + '''\tfi

\t# Setup firewall
\tucode "$HP_DIR/scripts/firewall_pre.uc"
\t[ "$outbound_node" = "nil" ] || utpl -S "$HP_DIR/scripts/firewall_post.ut" > "$RUN_DIR/fw4_post.nft"
\tfw4 reload >"/dev/null" 2>&1

\tlog "sing-box $(sing-box version -n) started."
}

service_started() {
\tconfig_load "$CONF"
\tlocal routing_mode outbound_node server_enabled
\tconfig_get routing_mode "config" "routing_mode" "bypass_mainland_china"
\tif [ "$routing_mode" != "custom" ]; then
\t\tconfig_get outbound_node "config" "main_node" "nil"
\telse
\t\tconfig_get outbound_node "routing" "default_outbound" "nil"
\tfi
\tconfig_get_bool server_enabled "server" "enabled" "0"
\tif [ "$outbound_node" = "nil" ] && [ "$server_enabled" = "0" ]; then
\t\treturn 0
\tfi

\t# Procd starts the instances after start_service() returns. Wait until
\t# sing-box stays up for a short settle window before activating DNS and
\t# TPROXY hijack, so a startup crash loop cannot blackhole the router.
\tlocal i stable=0 client_wanted=0 server_wanted=0
\t[ "$outbound_node" = "nil" ] || client_wanted=1
\t[ "$server_enabled" = "1" ] && server_wanted=1
\tfor i in 1 2 3 4 5; do
\t\tsleep 1
\t\tif homeproxy_running "$client_wanted" "$server_wanted"; then
\t\t\tstable=$((stable + 1))
\t\t\t[ "$stable" -ge 2 ] && break
\t\telse
\t\t\tstable=0
\t\tfi
\tdone
\tif [ "$stable" -lt 2 ]; then
\t\tlog "Error: sing-box failed to stay running; DNS/TPROXY hijack disabled."
\t\thomeproxy_network_down
\t\treturn 0
\tfi

\thomeproxy_network_up
}

'''

stop_pos = text.index("stop_service() {\n")
text = text[:stop_pos] + new_funcs + text[stop_pos:]

for needle in (
    mount_line.strip(),
    "homeproxy_running() {",
    "homeproxy_network_down() {",
    "homeproxy_network_up() {",
    "service_started() {",
):
    if needle not in text:
        raise SystemExit("homeproxy init: expected anchor missing after patch: " + needle)
if text.count("# DNSMasq rules") != 1 or text.count("# Setup firewall") != 1:
    raise SystemExit("homeproxy init: unexpected duplicate/missing DNS/firewall blocks")

with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("homeproxy init: startup readiness gate + firewall/DNS deferral applied")
PY
