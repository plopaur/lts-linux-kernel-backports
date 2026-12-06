# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Philipp Lopaur
# Apply a distro config to a kernel tree and check compatibility options.

# apply_config <srcdir> <config-file>
apply_config() {
    local src=$1 cfg=$2
    log "applying $(basename "$cfg")"
    cp "$cfg" "$src/.config"
    make -C "$src" -s olddefconfig
    # Never sign modules with a key from the original build host; a fresh one is generated.
    "$src/scripts/config" --file "$src/.config" \
        --set-str SYSTEM_TRUSTED_KEYS "" --set-str SYSTEM_REVOCATION_KEYS "" \
        --set-str LOCALVERSION "" --disable LOCALVERSION_AUTO
    make -C "$src" -s olddefconfig
}

# check_required <srcdir> <opt>...
# Each opt is "CONFIG_FOO=y", "CONFIG_FOO=m", or "CONFIG_FOO=n" (= not set).
# Options listed in the variant's IGNORE_OPTS are skipped.
check_required() {
    local src=$1; shift
    local opt name want have failed=0
    for opt in "$@"; do
        name=${opt%%=*} want=${opt#*=}
        # Options that do not exist for the variant's architecture (IGNORE_OPTS).
        case " ${IGNORE_OPTS[*]:-} " in *" $name "*) continue ;; esac
        have=$(sed -n "s/^$name=//p" "$src/.config")
        [ -n "$have" ] || have=n
        if [ "$have" != "$want" ]; then
            warn "compat option $name: want '$want', got '$have'"
            failed=1
        fi
    done
    [ "$failed" = 0 ] || die "compatibility check failed; adjust configs/ or the distro's REQUIRED_OPTS"
    log "compatibility options OK (${#} checked)"
}

# apply_extra <srcdir> <fragment>: set the options of an extra on top of the
# variant's config and check that every one of them stuck.
apply_extra() {
    local src=$1 frag=$2 opts=() opt name
    log "applying extra $(basename "$frag" .config)"
    # CONFIG_X=v and "# CONFIG_X is not set" lines, as CONFIG_X=v / CONFIG_X=n
    mapfile -t opts < <(sed -n 's/^\(CONFIG_[A-Za-z0-9_]*=.*\)$/\1/p
                                s/^# \(CONFIG_[A-Za-z0-9_]*\) is not set$/\1=n/p' "$frag")
    for opt in "${opts[@]}"; do
        name=${opt%%=*}
        sed -i "/^$name=/d; /^# $name is not set\$/d" "$src/.config"
        case $opt in
            *=n) echo "# $name is not set" ;;
            *)   echo "$opt" ;;
        esac >> "$src/.config"
    done
    make -C "$src" -s olddefconfig
    check_required "$src" "${opts[@]}"
}
