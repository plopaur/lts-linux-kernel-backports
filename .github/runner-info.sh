#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Log where a CI job runs, for later analysis of failures that may depend on
# the runner (e.g. the intermittent "HTTP 403: Resource not accessible by
# integration" when publishing a release): cloud, region, instance type, IP
# addresses, CPU, memory, disk, KVM, runner and image. Prints everything to the
# log and one table row to the job summary. Best effort: never fails the job.
set -u
export LC_ALL=C   # lscpu, free and df in English

t=3   # timeout (s) of each metadata request
get() { curl -fsS --max-time "$t" "$@" 2>/dev/null; }

# Cloud metadata: AWS (IMDSv2) or Azure (IMDS); GitHub may block both.
cloud="" region="" zone="" itype="" pubip_md=""
if tok=$(get -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' \
             http://169.254.169.254/latest/api/token) && [ -n "$tok" ]; then
    aws() { get -H "X-aws-ec2-metadata-token: $tok" "http://169.254.169.254/latest/meta-data/$1"; }
    cloud=aws region=$(aws placement/region) zone=$(aws placement/availability-zone)
    itype=$(aws instance-type) pubip_md=$(aws public-ipv4)
elif j=$(get -H Metadata:true 'http://169.254.169.254/metadata/instance?api-version=2021-02-01') &&
     [ -n "$j" ]; then
    cloud=azure
    region=$(jq -r '.compute.location // empty' <<<"$j")
    zone=$(jq -r '.compute.zone // empty' <<<"$j")
    itype=$(jq -r '.compute.vmSize // empty' <<<"$j")
    pubip_md=$(jq -r '.network.interface[0].ipv4.ipAddress[0].publicIpAddress // empty' <<<"$j")
fi
# The image's apt mirror names the cloud even when the metadata service is blocked.
# GitHub's images point apt at a mirror list (URIs: mirror+file:/etc/apt/apt-mirrors.txt,
# first line = highest priority); follow such references.
apt=${APT_DIR:-/etc/apt}
srcs=$(cat "$apt"/sources.list "$apt"/sources.list.d/*.list "$apt"/sources.list.d/*.sources \
           2>/dev/null | grep -v '^[[:space:]]*#')
while read -r f; do
    [ -z "$f" ] || srcs+=$'\n'$(cat "$f" 2>/dev/null)
done < <(grep -oE 'mirror\+file:[^[:space:]]+' <<<"$srcs" | sed 's/^mirror+file://' | sort -u)
mirror=$(grep -oE 'https?://[^[:space:]/]*archive\.ubuntu\.com' <<<"$srcs" | head -n 1)
[ -n "$mirror" ] || mirror=$(grep -oE 'https?://[^[:space:]/]+' <<<"$srcs" | head -n 1)
mirror=${mirror#*://}
# Unknown: show what apt is configured with, to fix this for the next run.
[ -n "$mirror" ] || mirror="? ($(grep -E '^(URIs:|deb )' <<<"$srcs" | sort -u | head -n 3 | xargs))"
if [ -z "$cloud" ]; then
    case $mirror in
        *.ec2.*)  cloud="aws (mirror)" region=${mirror%%.ec2.*} ;;
        azure.*)  cloud="azure (mirror)" ;;
    esac
fi
# Public address this runner uses for outgoing connections (as GitHub sees it).
pubip=$(get https://checkip.amazonaws.com | tr -d '[:space:]')
localip=$(hostname -I 2>/dev/null | xargs)

cpu=$(lscpu 2>/dev/null | sed -n 's/^Model name: *//p' | head -n 1)
cores=$(nproc 2>/dev/null)
mhz=$(awk -F: '/^cpu MHz/ { printf "%.0f", $2; exit }' /proc/cpuinfo 2>/dev/null)
maxmhz=$(lscpu 2>/dev/null | sed -n 's/^CPU max MHz: *//p' | head -n 1)
ghz=""
[ -z "$mhz" ] || ghz=$(awk -v m="$mhz" 'BEGIN { printf "%.2f", m / 1000 }')
mem=$(free -g 2>/dev/null | awk '/^Mem:/ { print $2 " GB, " $7 " GB available" }')
mounts=/; mountpoint -q /mnt 2>/dev/null && mounts="/ /mnt"   # /mnt: the Azure runners' temporary disk
# shellcheck disable=SC2086
disk=$(df -h --output=target,size,avail $mounts 2>/dev/null | awk 'NR > 1 { printf "%s%s %s free of %s", s, $1, $3, $2; s = "; " }')
kvm=no; [ -e /dev/kvm ] && kvm=yes

echo "::group::Runner info"
cat <<EOF
job:         ${GITHUB_WORKFLOW:-} / ${GITHUB_JOB:-} (run ${GITHUB_RUN_ID:-}, attempt ${GITHUB_RUN_ATTEMPT:-})
runner:      ${RUNNER_NAME:-} (${RUNNER_ENVIRONMENT:-}, ${RUNNER_OS:-} ${RUNNER_ARCH:-}), host $(hostname 2>/dev/null)
image:       ${ImageOS:-} ${ImageVersion:-}, kernel $(uname -r)
cloud:       ${cloud:-unknown}, region ${region:-?}${zone:+, zone $zone}, instance type ${itype:-?}
apt mirror:  ${mirror:-?}
public IP:   ${pubip:-?}${pubip_md:+ (metadata: $pubip_md)}
local IPs:   ${localip:-?}
CPU:         ${cpu:-?}, ${cores:-?} cores, ${ghz:-?} GHz now${maxmhz:+, max ${maxmhz} MHz}
memory:      ${mem:-?}
disk:        ${disk:-?}
KVM:         $kvm
time (UTC):  $(date -u +%FT%TZ)
EOF
lscpu 2>/dev/null | grep -E '^(Architecture|CPU\(s\)|Thread|Core|Socket|Vendor ID|Hypervisor vendor|Virtualization|L3 cache)' || true
echo "::endgroup::"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        echo "| Runner | Cloud, region | Type | Public IP | CPU | GHz | Cores | Memory | Disk |"
        echo "|---|---|---|---|---|---|---|---|---|"
        echo "| ${RUNNER_NAME:-?} (${GITHUB_JOB:-}) | ${cloud:-?}, ${region:-?} | ${itype:-?} | ${pubip:-?} | ${cpu:-?} | ${ghz:-?} | ${cores:-?} | ${mem:-?} | ${disk:-?} |"
        echo
    } >> "$GITHUB_STEP_SUMMARY"
fi
exit 0
