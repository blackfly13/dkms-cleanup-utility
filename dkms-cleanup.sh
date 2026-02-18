#!/usr/bin/env bash

# DKMS Cleanup Utility
# Scans /var/lib/dkms for:
#   1. Broken modules (missing source directory)
#   2. Stale kernel-specific builds for uninstalled kernels
#

set -euo pipefail

DKMS_DIR="/var/lib/dkms"
MODULES_DIR="/usr/lib/modules"

REMOVED=0
REMOVED_LIST=()
TO_REMOVE=()
DRY_RUN=false
INTERACTIVE=false
LOGFILE=""

###############################################################################
print_help() {
    cat <<EOF
Usage: $0 [options]

Options:
  --dry-run           Show what would be removed without deleting
  --interactive       Ask before deleting each entry
  --log <file>        Write output to the specified logfile
  --help              Show this help message and exit

Description:
  Scans for broken DKMS modules (missing source directories)
  and stale kernel-specific builds for uninstalled kernels.
EOF
}

###############################################################################
log() {
    echo "$1"
    if [[ -n "$LOGFILE" ]]; then
        echo "$1" >> "$LOGFILE"
    fi
}

###############################################################################
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            --interactive)
                INTERACTIVE=true
                shift
                ;;
            --log)
                LOGFILE="$2"
                shift 2
                ;;
            --help)
                print_help
                exit 0
                ;;
            *)
                log "Unknown option: $1"
                print_help
                exit 1
                ;;
        esac
    done
}

###############################################################################
require_root() {
    if [[ $EUID -ne 0 ]]; then
        echo "This script must be run as root."
        exit 1
    fi
}

###############################################################################
get_installed_kernels() {
    mapfile -t INSTALLED_KERNELS < <(
        find "$MODULES_DIR" -mindepth 1 -maxdepth 1 -type d -printf "%f\n"
    )
}

###############################################################################
scan_dkms() {
    log "Scanning for broken DKMS modules and stale builds..."
    get_installed_kernels

    for module in "$DKMS_DIR"/*; do
        [[ -d "$module" ]] || continue
        mod_name=$(basename "$module")

        for version in "$module"/*; do
            [[ -d "$version" ]] || continue
            ver_name=$(basename "$version")

            src_dir="$version/source"

            # Broken module (missing source)
            if [[ ! -d "$src_dir" ]]; then
                log "Broken DKMS module: $mod_name/$ver_name (missing source)"
                TO_REMOVE+=("$version")
                continue
            fi

            # Check kernel builds
            for kernel_build in "$version"/*; do
                [[ -d "$kernel_build" ]] || continue
                build_name=$(basename "$kernel_build")

                [[ "$build_name" == "source" ]] && continue

                if ! printf '%s\n' "${INSTALLED_KERNELS[@]}" | grep -Fxq "$build_name"; then
                    log "Stale DKMS build: $mod_name/$ver_name/$build_name"
                    TO_REMOVE+=("$kernel_build")
                fi
            done
        done
    done

    # Remove duplicates
    mapfile -t TO_REMOVE < <(printf "%s\n" "${TO_REMOVE[@]}" | sort -u)
}

###############################################################################
confirm_global() {

    if [[ ${#TO_REMOVE[@]} -eq 0 ]]; then
        log "No broken or stale DKMS modules found."
        exit 0
    fi

    log ""
    log "The following DKMS entries are marked for removal:"

    if command -v column >/dev/null; then
        printf "%s\n" "${TO_REMOVE[@]}" | column
    else
        printf "%s\n" "${TO_REMOVE[@]}"
    fi

    log ""

    if $DRY_RUN; then
        log "Dry run complete. No changes made."
        exit 0
    fi

    read -rp "Proceed with deletion? [y/N]: " confirm
    [[ ! "$confirm" =~ ^[Yy]$ ]] && {
        log "Operation cancelled."
        exit 0
    }
}

###############################################################################
perform_removal() {

    for path in "${TO_REMOVE[@]}"; do

        # Safety check: ensure path is inside DKMS directory
        if [[ "$path" != "$DKMS_DIR/"* ]]; then
            log "Safety check failed for: $path"
            continue
        fi

        if $INTERACTIVE; then
            read -rp "Remove $path? [y/N]: " confirm
            [[ ! "$confirm" =~ ^[Yy]$ ]] && continue
        fi

        if rm -rf --one-file-system "$path"; then
            log "Removed: $path"
            ((REMOVED++))
            REMOVED_LIST+=("$path")
        else
            log "Failed to remove: $path"
        fi
    done
}

###############################################################################
print_summary() {
    log ""
    log "Cleanup complete. Removed $REMOVED item(s)."

    if [[ "$REMOVED" -gt 0 ]]; then
        log ""
        log "Removed entries:"
        if command -v column >/dev/null; then
            printf "%s\n" "${REMOVED_LIST[@]}" | column
        else
            printf "%s\n" "${REMOVED_LIST[@]}"
        fi
    fi
}

###############################################################################
main() {
    require_root
    parse_arguments "$@"
    scan_dkms
    confirm_global
    perform_removal
    print_summary
}

main "$@"
