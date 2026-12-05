#!/usr/bin/env bash
# Print which distros have booted a release, from the distro table in README.md
# (columns Distro | Variant | VMware | KVM | Hardware), as Markdown for the
# release notes. Usage: tests/tested-summary.sh [README.md]
set -euo pipefail

readme=${1:-$(dirname "$(readlink -f "$0")")/../README.md}

awk -F'|' '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    /^\| Distro +\| Variant +\| VMware +\| KVM +\| Hardware +\|/ { table = 1; next }
    table && /^\|-/ { next }
    table && !/^\|/ { exit }
    table {
        distro = trim($2); total++
        line = ""
        for (i = 4; i <= 6; i++) {
            cell = trim($i)
            if (cell != "-" && cell != "") line = line (line ? "; " : "") env[i] " " cell
        }
        if (line) { tested[++n] = "- " distro ": " line } else { untested[++m] = distro }
    }
    BEGIN { env[4] = "VMware"; env[5] = "KVM"; env[6] = "hardware" }
    END {
        if (!total) { print "tested-summary: distro table not found" > "/dev/stderr"; exit 1 }
        print "Booted so far (release per environment; 64-bit unless marked 32-bit):"
        print ""
        if (n) for (i = 1; i <= n; i++) print tested[i]
        else print "- none yet"
        if (m) {
            print ""
            printf "Only config-checked so far: "
            for (i = 1; i <= m; i++) printf "%s%s", untested[i], (i < m ? ", " : ".\n")
        }
        print ""
        print "`(CI)`: booted only by the userspace boot test of the CI build (init and udev start), not production use; one image per row, the tested version is named where a row covers several. `(production)`: runs that distro in real use."
    }
' "$readme"
