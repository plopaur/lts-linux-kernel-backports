#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Test .github/release-notes.sh with sample file names, offline and without a
# build: the package names follow from ./build.sh --print-variants, and a fake
# gh answers with sample releases and commits (the script's own jq queries run
# on them). Takes a few seconds.
#
# Usage: tests/release-notes-test.sh [<file>]   # <file>: save the sample notes
#
# Checks: every variant has its table row and install block, every package link
# names an existing file, links into docs/INSTALLING.md and README.md point to
# existing headings, the parts that depend on the release (changes, revision,
# only some distros) appear when they should, and a missing package or an error
# from GitHub stops the script. Needs jq.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
ok()  { echo "ok: $1"; }
bad() { echo "FAILED: $1"; failed=1; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

export VERSION=6.12.99 GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=owner/repo
export GH_REPO=owner/repo GITHUB_SHA=0123456789 GITHUB_RUN_ID=1

# The fake gh: prints $work/<releases|compare>.json through the -q query.
mkdir "$work/bin"
cat > "$work/bin/gh" <<GH
#!/usr/bin/env bash
[ ! -e "$work/gh-fails" ] || { echo "HTTP 502" >&2; exit 1; }
case "\$1 \$2" in
    "release list") file=releases ;;
    "api repos/owner/repo/compare/"*) file=compare; echo "\$2" > "$work/compared" ;;
    *) echo "unexpected: gh \$*" >&2; exit 1 ;;
esac
while [ "\$1" != -q ]; do shift; done
jq -r "\$2" "$work/\$file.json"
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH"

# Both older releases were built from the same commit (same createdAt), newest
# first as gh lists them: the previous release is the last one published.
cat > "$work/releases.json" <<'JSON'
[{"tagName":"v6.12.98-1","createdAt":"2026-01-01T00:00:00Z","publishedAt":"2026-01-09T00:00:00Z"},
 {"tagName":"v6.12.97-1","createdAt":"2026-01-01T00:00:00Z","publishedAt":"2026-01-02T00:00:00Z"}]
JSON
no_commits='{"commits":[]}'
commits='{"commits":[{"parents":[1],"commit":{"message":"First change\n\nIts details"}},
 {"parents":[1,2],"commit":{"message":"Merge something"}},
 {"parents":[1],"commit":{"message":"Second change"}}]}'

# variants [<build.sh args>...]: set MATRIX and create the files in dist/, like
# the resolve and build jobs do.
variants() {
    MATRIX=$("$root/build.sh" --print-variants "$@" | jq -Rsc '
        split("\n") | map(select(length > 0) | split("\t")
          | {variant: .[0], format: .[1], suffix: .[2], distros: .[3], title: .[4]}) | {include: .}')
    export MATRIX
    rm -rf "$work/dist"; mkdir "$work/dist"
    local fmt suffix arch p r=${TAG##*-}
    while IFS=$'\t' read -r fmt suffix; do
        case $fmt in
            deb) arch=amd64; case $suffix in *-686*) arch=i386 ;; esac
                 for p in image headers; do
                     touch "$work/dist/linux-$p-$VERSION${suffix}_$VERSION-${r}_$arch.deb"
                 done ;;
            rpm) for p in kernel kernel-devel; do
                     touch "$work/dist/$p-$VERSION${suffix//-/_}-$r.x86_64.rpm"
                 done ;;
        esac
    done < <(jq -r '.include[] | [.format, .suffix] | @tsv' <<<"$MATRIX")
}
notes() { "$root/.github/release-notes.sh" "$work/dist" > "$work/notes.md" 2> "$work/err"; }
has()   { grep -qF -- "$1" "$work/notes.md"; }
hasnt() { ! has "$1"; }
count() { grep -c -- "$1" "$work/notes.md" || true; }

# anchors <markdown file>: the anchors GitHub gives its headings.
anchors() {
    awk '/^```/ { code = !code } !code && /^#+ / { sub(/^#+ /, ""); print }' "$1" |
        tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9 _-]//g' -e 's/ /-/g'
}
links_ok() {   # every package link and curl/dpkg/rpm file name exists in dist/
    local f n=0 rc=0
    while read -r f; do
        n=$((n + 1))
        [ -e "$work/dist/$f" ] || { echo "  no such file: $f"; rc=1; }
    done < <(grep -oE '(linux-(image|headers)|kernel(-devel)?)-[0-9][A-Za-z0-9._-]*\.(deb|rpm)' "$work/notes.md" | sort -u)
    [ "$n" = "$(find "$work/dist" -type f | wc -l)" ] || { echo "  $n of the files in dist/ are named"; rc=1; }
    return $rc
}
anchors_ok() {
    local file a rc=0
    for file in docs/INSTALLING.md README.md; do
        anchors "$root/$file" > "$work/anchors"
        while read -r a; do
            grep -qxF -- "$a" "$work/anchors" || { echo "  no heading #$a in $file"; rc=1; }
        done < <(grep -oE "$file#[a-z0-9_-]+" "$work/notes.md" | sed 's/.*#//' | sort -u)
    done
    return $rc
}

echo "== all distros, revision 1, only a new kernel version"
export TAG=v$VERSION-1
echo "$no_commits" > "$work/compare.json"
variants
n=$(jq '.include | length' <<<"$MATRIX")
check "runs" notes || cat "$work/err"
check "$n table rows" [ "$(count '^| .*\.\(deb\|rpm\))')" = "$n" ]
check "$n install blocks" [ "$(count '^<details>$') $(count '^</details>$')" = "$n $n" ]
check "every variant's title" bash -c 'jq -r ".include[].title" <<<"$MATRIX" | while read -r t; do
    grep -qF "<summary><b>$t</b></summary>" "$1" && grep -qF "| $t |" "$1" || { echo "  $t"; exit 1; }; done' _ "$work/notes.md"
check "package links" links_ok
check "links to headings" anchors_ok
check "compares with the release published last" grep -qx 'repos/owner/repo/compare/v6.12.98-1\.\.\.0123456789' "$work/compared"
check "no list of changes" hasnt "Changes in this repository"
check "no hint about revisions" hasnt "earlier revision"
[ -z "${1:-}" ] || cp "$work/notes.md" "$1"

echo "== revision 2, with changes"
export TAG=v$VERSION-2
echo "$commits" > "$work/compare.json"
variants
check "runs" notes || cat "$work/err"
check "changes since the previous release" has "Changes in this repository since v6.12.98-1:"
check "subjects only, no merges" [ "$(grep -E '^- .*(change|Merge)' "$work/notes.md" | paste -sd'|')" = "- First change|- Second change" ]
check "hint about revisions" has "Already installed an earlier revision of $VERSION?"
check "package links" links_ok
check "links to headings" anchors_ok

echo "== only one distro"
variants -d centos-7
check "runs" notes || cat "$work/err"
check "lists the distro instead of the variant's title" has "<summary><b>centos-7 (el)</b></summary>"
check "package links" links_ok

echo "== errors"
variants
rm "$work"/dist/linux-headers-*ubuntu*
if notes; then bad "a missing package stops it"; else check "a missing package stops it" grep -q 'missing package .*linux-headers.*ubuntu' "$work/err"; fi
variants
touch "$work/gh-fails"
if notes; then bad "an error from GitHub stops it"; else ok "an error from GitHub stops it"; fi

[ "$failed" = 0 ] || { echo "release notes test FAILED"; exit 1; }
echo "release notes test passed"
