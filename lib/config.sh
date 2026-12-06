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

# save_config <srcdir> <config-file>: store resolved config back into the repo.
save_config() {
    # Keep the license header of the existing file (the kernel's .config has
    # none). Without the "# Linux/x86 <version> Kernel Configuration" line: the
    # config is kept across versions, the line would only show when it was last
    # saved.
    local header=""
    [ -f "$2" ] && header=$(sed -n '/^# \(SPDX-License-Identifier:\|Copyright \)/!q; p' "$2")
    { [ -z "$header" ] || printf '%s\n' "$header"
      sed '/^# Linux\/[a-z0-9_]* [0-9.]* Kernel Configuration$/d' "$1/.config"
    } > "$2.tmp" && mv "$2.tmp" "$2"
    log "saved resolved config to ${2#"$ROOT_DIR"/}"
}
