#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Start the release build as soon as kernel.org has a new kernel. To be run every
# 15 minutes by cron or a systemd timer on a machine that is always on, because
# GitHub starts only few of the workflow's scheduled runs (docs/RELEASES.md).
#
# Usage: tools/trigger-build.sh [-n]      # -n: only say what it would do
#
# Starts build.yml with only_new=true when the latest version of the series has
# no release yet, no run of the workflow is active, and no release build failed
# in the last RETRY_HOURS. The workflow checks again itself, so a needless
# start ends after seconds and never makes a second release.
# Prints nothing when there is nothing to do (cron mails any output); -n and
# errors always print. Exit status: 0 nothing to do or started, 1 error.
#
# One file, without the rest of the repository. Needs curl, jq and gh (2.0 or
# later), logged in or with GH_TOKEN: a fine-grained token for only this
# repository with "Actions: read and write" is enough.
# Environment: REPO, SERIES, RETRY_HOURS (defaults below).
set -euo pipefail

REPO=${REPO:-plopaur/lts-linux-kernel-backports}
SERIES=${SERIES:-6.12}
RETRY_HOURS=${RETRY_HOURS:-6}
RELEASES_URL=${RELEASES_URL:-https://www.kernel.org/releases.json}

dry=0
case ${1:-} in
    '') ;;
    -n) dry=1 ;;
    *)  echo "usage: $0 [-n]" >&2; exit 1 ;;
esac
die()  { echo "$(date -u +%FT%TZ) trigger-build: $*" >&2; exit 1; }
say()  { echo "$(date -u +%FT%TZ) $*"; }
idle() { [ "$dry" = 0 ] || say "nothing to do: $*"; exit 0; }

version=$(curl -fsS --retry 3 --max-time 30 "$RELEASES_URL" | jq -r --arg s "$SERIES." '
    [.releases[].version | select(startswith($s) and test("^[0-9.]+$"))]
    | max_by(split(".") | map(tonumber)) // empty') || die "cannot read $RELEASES_URL"
[ -n "$version" ] || die "no $SERIES release in $RELEASES_URL"

# Any revision counts, like in the workflow.
tags=$(gh api --paginate "repos/$REPO/releases?per_page=100" -q '.[].tag_name') || die "cannot list the releases of $REPO"
if grep -qE "^v${version//./\\.}-[0-9]+$" <<<"$tags"; then idle "$version is released"; fi

runs=$(gh api "repos/$REPO/actions/workflows/build.yml/runs?per_page=50") || die "cannot list the runs of $REPO"
active=$(jq -r '[.workflow_runs[] | select(.status != "completed") | .html_url] | first // empty' <<<"$runs")
[ -z "$active" ] || idle "$version is new, but a run is active: $active"
# A build that fails would fail again: do not repeat it every 15 minutes.
failed=$(jq -r --argjson h "$RETRY_HOURS" '[.workflow_runs[]
    | select(.conclusion == "failure" or .conclusion == "timed_out")
    | select((.updated_at | fromdate) > (now - $h * 3600)) | .html_url] | first // empty' <<<"$runs")
[ -z "$failed" ] || idle "$version is new, but a build failed in the last $RETRY_HOURS hours: $failed"

if [ "$dry" = 1 ]; then say "would start the release build of $version"; exit 0; fi
branch=$(gh api "repos/$REPO" -q .default_branch) || die "cannot read $REPO"
jq -n --arg ref "$branch" '{ref: $ref, inputs: {only_new: "true"}}' |
    gh api -X POST "repos/$REPO/actions/workflows/build.yml/dispatches" --input - >/dev/null || die "cannot start the build of $version"
say "started the release build of $version: https://github.com/$REPO/actions/workflows/build.yml"
