#!/usr/bin/env bash
# ==============================================================================
# TermDrop Installer
# Installs termdrop into ~/.local/bin/termdrop
# ==============================================================================

set -euo pipefail

# ANSI color codes
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    readonly C_RESET='\033[0m'
    readonly C_BOLD='\033[1m'
    readonly C_GREEN='\033[32m'
    readonly C_YELLOW='\033[33m'
    readonly C_CYAN='\033[36m'
    readonly C_RED='\033[31m'
else
    readonly C_RESET=''
    readonly C_BOLD=''
    readonly C_GREEN=''
    readonly C_YELLOW=''
    readonly C_CYAN=''
    readonly C_RED=''
fi

INSTALL_DIR="${HOME}/.local/bin"
TARGET_BIN="${INSTALL_DIR}/termdrop"
SCRIPT_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/termdrop.sh"

log_info() {
    printf '%b[i]%b %s\n' "${C_CYAN}" "${C_RESET}" "$*"
}

log_success() {
    printf '%b[✓]%b %b%s%b\n' "${C_GREEN}" "${C_RESET}" "${C_BOLD}" "$*" "${C_RESET}"
}

log_warn() {
    printf '%b[!]%b %s\n' "${C_YELLOW}" "${C_RESET}" "$*" >&2
}

log_error() {
    printf '%b[✗] Error:%b %s\n' "${C_RED}" "${C_RESET}" "$*" >&2
}

do_uninstall() {
    if [[ -f "${TARGET_BIN}" ]]; then
        rm -f "${TARGET_BIN}"
        log_success "TermDrop has been uninstalled from ${TARGET_BIN}."
    else
        log_warn "TermDrop was not found in ${TARGET_BIN}."
    fi
    exit 0
}

do_install() {
    if [[ ! -f "${SCRIPT_SRC}" ]]; then
        log_error "Source script not found at '${SCRIPT_SRC}'."
        exit 1
    fi

    log_info "Ensuring install directory exists: ${INSTALL_DIR}"
    mkdir -p "${INSTALL_DIR}"

    log_info "Installing termdrop -> ${TARGET_BIN}"
    cp "${SCRIPT_SRC}" "${TARGET_BIN}"
    chmod +x "${TARGET_BIN}"

    log_success "TermDrop successfully installed to ${TARGET_BIN}!"

    # Check if ~/.local/bin is in PATH
    if [[ ":${PATH}:" != *":${INSTALL_DIR}:"* ]]; then
        printf '\n'
        log_warn "'${INSTALL_DIR}' is not currently in your system PATH."
        printf 'To run %btermdrop%b from any directory, add this line to your shell configuration (~/.bashrc or ~/.zshrc):\n' "${C_BOLD}" "${C_RESET}"
        # shellcheck disable=SC2016
        printf '    %bexport PATH="$HOME/.local/bin:$PATH"%b\n\n' "${C_CYAN}" "${C_RESET}"
        printf 'Then reload your shell:\n'
        printf '    %bsource ~/.bashrc%b\n' "${C_CYAN}" "${C_RESET}"
    else
        printf '\nYou can now run %btermdrop <file>%b directly from your terminal!\n' "${C_BOLD}" "${C_RESET}"
    fi
}

main() {
    if [[ "${1:-}" == "--uninstall" || "${1:-}" == "-u" ]]; then
        do_uninstall
    else
        do_install
    fi
}

main "$@"
