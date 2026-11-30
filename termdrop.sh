#!/usr/bin/env bash
# ==============================================================================
# TermDrop - Fast, secure, local file transfer from Linux terminal to phone.
# Course: CSET-213 (Linux & Shell Programming)
# Shell: Bash (with set -euo pipefail)
# ==============================================================================

set -euo pipefail

# ------------------------------------------------------------------------------
# Global Constants & Defaults
# ------------------------------------------------------------------------------
readonly VERSION="1.1.1"
readonly DEFAULT_PORT=8000
readonly DEFAULT_TIMEOUT=120

# Color codes (disabled if stdout is not a TTY or NO_COLOR is set)
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    readonly C_RESET='\033[0m'
    readonly C_BOLD='\033[1m'
    readonly C_DIM='\033[2m'
    readonly C_GREEN='\033[32m'
    readonly C_YELLOW='\033[33m'
    readonly C_CYAN='\033[36m'
    readonly C_RED='\033[31m'
else
    readonly C_RESET=''
    readonly C_BOLD=''
    readonly C_DIM=''
    readonly C_GREEN=''
    readonly C_YELLOW=''
    readonly C_CYAN=''
    readonly C_RED=''
fi

# Mutable runtime variables
TARGET_FILE=""
USE_TOKEN=1
TOKEN=""
FORCE_ARCHIVE=0
CUSTOM_PORT=""
TIMEOUT="${DEFAULT_TIMEOUT}"
LOCAL_IP=""
ASSIGNED_PORT=""
TMP_DIR=""
WWW_DIR=""
ARCHIVE_DIR=""
LOG_FILE=""
SERVER_PID=""
SERVER_STARTED=0
CLEANUP_DONE=0

# ------------------------------------------------------------------------------
# Helper & Logging Functions
# ------------------------------------------------------------------------------
log_info() {
    printf '%b[i]%b %b\n' "${C_CYAN}" "${C_RESET}" "$*"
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

# ------------------------------------------------------------------------------
# UI Banner & Help
# ------------------------------------------------------------------------------
print_banner() {
    printf '%b%s%b\n' "${C_CYAN}" "  ____  _____ ____  __  __ ____  ____   ___  ____  " "${C_RESET}"
    printf '%b%s%b\n' "${C_CYAN}" " |_   _|| ____|  _ \|  \/  |  _ \|  _ \ / _ \|  _ \ " "${C_RESET}"
    printf '%b%s%b\n' "${C_CYAN}" "   | |  |  _| | |_) | |\/| | | | | |_) | | | | |_) |" "${C_RESET}"
    printf '%b%s%b\n' "${C_CYAN}" "   | |  | |___|  _ <| |  | | |_| |  _ <| |_| |  __/ " "${C_RESET}"
    printf '%b%s%b\n' "${C_CYAN}" "   |_|  |_____|_| \_\_|  |_|____/|_| \_\\\\___/|_|    " "${C_RESET}"
    printf '%b%s%b\n' "${C_DIM}" " Local terminal-to-mobile file drop utility (v${VERSION})" "${C_RESET}"
    printf "\n"
}

print_security_note() {
    printf '%b%bSecurity Notice:%b\n' "${C_YELLOW}" "${C_BOLD}" "${C_RESET}"
    printf '  • TermDrop serves strictly on your local subnet (%b%s%b).\n' "${C_CYAN}" "${LOCAL_IP}" "${C_RESET}"
    if [[ "${USE_TOKEN}" -eq 1 ]]; then
        printf '  • Protected by a random one-time path token (%b%s%b).\n' "${C_GREEN}" "${TOKEN}" "${C_RESET}"
    else
        printf '  • %bWarning:%b Token protection disabled (--no-token).\n' "${C_YELLOW}" "${C_RESET}"
    fi
    printf '  • Directory listing is prevented; only the target file is accessible.\n'
    printf '  • The server shuts down automatically immediately after download or on timeout.\n\n'
}

show_help() {
    cat << EOF
TermDrop - Transfer a file or directory from Linux terminal to phone over local Wi-Fi/LAN.

USAGE:
    termdrop [OPTIONS] <FILE_OR_DIRECTORY>

ARGUMENTS:
    <FILE_OR_DIRECTORY>     Path to the file or directory you want to transfer

OPTIONS:
    -p, --port <PORT>       Specify a custom listening port (default: ${DEFAULT_PORT})
    -t, --timeout <SECONDS> Maximum server run time before auto-stop (default: ${DEFAULT_TIMEOUT}s)
    -a, --archive           Force archive mode (compresses target into .tar.gz)
    --no-token              Disable the random one-time URL token
    -h, --help              Display this help message and exit
    -v, --version           Display version information and exit

EXAMPLES:
    termdrop document.pdf
    termdrop my_project_folder/             # Automatically archives to my_project_folder.tar.gz
    termdrop -a large_log.txt               # Forces compression to large_log.txt.tar.gz
    termdrop -p 8080 report.csv
    termdrop --timeout 60 "vacation photo.jpg"
    termdrop --no-token shared_doc.txt

NOTES:
    Your phone must be connected to the same local Wi-Fi or LAN network.
    Directories are automatically packed into .tar.gz in an isolated sandbox.
    Random URL token is enabled by default to prevent unauthorized network access.
    The server stops automatically after the first successful download.
EOF
}

show_version() {
    printf 'TermDrop version %s\n' "${VERSION}"
    printf 'Developed for CSET-213: Linux & Shell Programming\n'
}

# ------------------------------------------------------------------------------
# Dependency Verification
# ------------------------------------------------------------------------------
check_dependencies() {
    local missing=()

    if ! command -v ip >/dev/null 2>&1; then
        missing+=("ip (iproute2)")
    fi

    if ! command -v python3 >/dev/null 2>&1 && ! command -v nc >/dev/null 2>&1; then
        missing+=("python3 (or netcat)")
    fi

    if ! command -v qrencode >/dev/null 2>&1; then
        missing+=("qrencode")
    fi

    if ! command -v tar >/dev/null 2>&1; then
        missing+=("tar")
    fi

    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "Missing required dependencies:"
        for dep in "${missing[@]}"; do
            printf '  - %s\n' "${dep}" >&2
        done
        printf '\nInstall them using your package manager:\n' >&2
        printf '  %bArch Linux:%b   sudo pacman -S qrencode python iproute2 tar\n' "${C_BOLD}" "${C_RESET}" >&2
        printf '  %bUbuntu/Debian:%b sudo apt install qrencode python3 iproute2 tar\n' "${C_BOLD}" "${C_RESET}" >&2
        exit 1
    fi
}

# ------------------------------------------------------------------------------
# Staging Sandbox Setup
# ------------------------------------------------------------------------------
init_staging_dirs() {
    if [[ -z "${TMP_DIR}" || ! -d "${TMP_DIR}" ]]; then
        TMP_DIR=$(mktemp -d -t termdrop.XXXXXX 2>/dev/null || mktemp -d /tmp/termdrop.XXXXXX)
        chmod 700 "${TMP_DIR}"
    fi

    WWW_DIR="${TMP_DIR}/www"
    ARCHIVE_DIR="${TMP_DIR}/archives"
    mkdir -p "${WWW_DIR}" "${ARCHIVE_DIR}"

    # Protect root from directory listing
    touch "${WWW_DIR}/index.html"
    LOG_FILE="${TMP_DIR}/server.log"
    touch "${LOG_FILE}"
}

# ------------------------------------------------------------------------------
# Token Generation (High-entropy random path slug)
# ------------------------------------------------------------------------------
generate_token() {
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import secrets; print(secrets.token_hex(6))' 2>/dev/null
    elif [[ -r /dev/urandom ]]; then
        od -An -tx1 -N6 /dev/urandom 2>/dev/null | tr -d ' \n'
    else
        printf '%04x%04x%04x' "$$" "$RANDOM" "$SECONDS"
    fi
}

# ------------------------------------------------------------------------------
# File & Directory Validation (Auto-archive support)
# ------------------------------------------------------------------------------
validate_file() {
    local target="$1"

    if [[ -z "${target}" ]]; then
        log_error "No target file or directory specified."
        printf "Try 'termdrop --help' for usage instructions.\n" >&2
        exit 1
    fi

    if [[ ! -e "${target}" ]]; then
        log_error "Target does not exist: '${target}'"
        exit 1
    fi

    init_staging_dirs

    if [[ -d "${target}" || ${FORCE_ARCHIVE} -eq 1 ]]; then
        if ! command -v tar >/dev/null 2>&1; then
            log_error "'tar' is required to create archives, but was not found."
            exit 1
        fi

        # Strip any trailing slashes cleanly
        local clean_target="${target%/}"
        local target_base
        target_base=$(basename -- "${clean_target}")

        if [[ -d "${target}" ]]; then
            log_info "Target is a directory: '${C_BOLD}${clean_target}${C_RESET}'. Auto-archiving to tar.gz..."
        else
            log_info "Archive flag requested for file: '${C_BOLD}${clean_target}${C_RESET}'."
        fi

        local archive_file="${ARCHIVE_DIR}/${target_base}.tar.gz"
        local abs_target
        abs_target=$(cd "$(dirname -- "${clean_target}")" && pwd)/$(basename -- "${clean_target}")

        if ! tar -czf "${archive_file}" -C "$(dirname -- "${abs_target}")" "$(basename -- "${abs_target}")"; then
            log_error "Failed to create archive for '${target}'."
            exit 1
        fi

        TARGET_FILE="${archive_file}"
        target="${TARGET_FILE}"
        log_success "Archive created successfully: $(basename -- "${archive_file}")"
    elif [[ ! -f "${target}" ]]; then
        log_error "'${target}' is not a regular file or directory (e.g. socket, FIFO, device)."
        exit 1
    fi

    if [[ ! -r "${target}" ]]; then
        log_error "Permission denied: cannot read '${target}'"
        exit 1
    fi

    # Check file size for status reporting
    local size_bytes
    size_bytes=$(wc -c < "${target}" 2>/dev/null || stat -c%s "${target}" 2>/dev/null || echo 0)
    local human_size
    if command -v numfmt >/dev/null 2>&1; then
        human_size=$(numfmt --to=iec --suffix=B "${size_bytes}" 2>/dev/null || echo "${size_bytes} bytes")
    else
        human_size="${size_bytes} bytes"
    fi

    local base
    base=$(basename -- "${target}")
    log_info "Target payload: ${C_BOLD}${base}${C_RESET} (${human_size})"
}

# ------------------------------------------------------------------------------
# IP Address Detection (< 1s, works on Wi-Fi and Ethernet)
# ------------------------------------------------------------------------------
detect_ip() {
    local detected_ip=""

    # 1. Primary method: route lookup for an external IP
    # Does not send packets; queries kernel routing table for preferred source IPv4
    detected_ip=$(ip route get 1.1.1.1 2>/dev/null | awk '{
        for (i = 1; i <= NF; i++) {
            if ($i == "src") {
                print $(i+1);
                exit;
            }
        }
    }')

    # 2. Fallback: inspect the interface that holds the default route
    if [[ -z "${detected_ip}" ]]; then
        local default_dev
        default_dev=$(ip -4 route show default 2>/dev/null | awk '{
            for (i = 1; i <= NF; i++) {
                if ($i == "dev") {
                    print $(i+1);
                    exit;
                }
            }
        }')

        if [[ -n "${default_dev}" ]]; then
            detected_ip=$(ip -4 -o addr show dev "${default_dev}" scope global 2>/dev/null | awk '{
                split($4, a, "/");
                print a[1];
                exit;
            }')
        fi
    fi

    # 3. Final fallback: pick first non-loopback global IPv4 address
    if [[ -z "${detected_ip}" ]]; then
        detected_ip=$(ip -4 -o addr show scope global 2>/dev/null | awk '{
            split($4, a, "/");
            print a[1];
            exit;
        }')
    fi

    # Validate detected IP against IPv4 format
    local ipv4_regex='^([0-9]{1,3}\.){3}[0-9]{1,3}$'
    if [[ -z "${detected_ip}" || ! "${detected_ip}" =~ ${ipv4_regex} ]]; then
        log_error "No active local IPv4 network interface found."
        printf "Please ensure your machine is connected to a local Wi-Fi or Ethernet network.\n" >&2
        exit 1
    fi

    LOCAL_IP="${detected_ip}"
    log_info "Detected local IPv4: ${C_BOLD}${LOCAL_IP}${C_RESET}"
}

# ------------------------------------------------------------------------------
# Port Selection & Availability Check
# ------------------------------------------------------------------------------
is_port_in_use() {
    local test_ip="$1"
    local test_port="$2"

    if command -v python3 >/dev/null 2>&1; then
        python3 -c "import socket; s = socket.socket(socket.AF_INET, socket.SOCK_STREAM); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('${test_ip}', ${test_port})); s.close()" 2>/dev/null
        local res=$?
        if [[ ${res} -ne 0 ]]; then
            return 0 # In use
        fi
        return 1 # Free
    fi

    # Fallback using bash socket probe
    if (exec 6<>/dev/tcp/"${test_ip}"/"${test_port}") 2>/dev/null; then
        exec 6>&-
        return 0 # In use
    fi

    # Check with ss if available
    if command -v ss >/dev/null 2>&1; then
        if ss -tln | grep -qE "(:${test_port}\b)"; then
            return 0
        fi
    fi

    return 1 # Appears free
}

select_port() {
    if [[ -n "${CUSTOM_PORT}" ]]; then
        if ! [[ "${CUSTOM_PORT}" =~ ^[0-9]+$ ]] || (( CUSTOM_PORT < 1024 || CUSTOM_PORT > 65535 )); then
            log_error "Invalid port '${CUSTOM_PORT}'. Port must be an integer between 1024 and 65535."
            exit 1
        fi

        if is_port_in_use "${LOCAL_IP}" "${CUSTOM_PORT}"; then
            log_error "Requested port ${CUSTOM_PORT} is already in use on ${LOCAL_IP}."
            exit 1
        fi
        ASSIGNED_PORT="${CUSTOM_PORT}"
        log_info "Using custom port: ${C_BOLD}${ASSIGNED_PORT}${C_RESET}"
    else
        local candidate="${DEFAULT_PORT}"
        local max_port=8100
        while (( candidate <= max_port )); do
            if ! is_port_in_use "${LOCAL_IP}" "${candidate}"; then
                ASSIGNED_PORT="${candidate}"
                break
            fi
            candidate=$(( candidate + 1 ))
        done

        if [[ -z "${ASSIGNED_PORT}" ]]; then
            log_error "Unable to find an open port in range ${DEFAULT_PORT}-${max_port}."
            exit 1
        fi

        if [[ "${ASSIGNED_PORT}" != "${DEFAULT_PORT}" ]]; then
            log_warn "Default port ${DEFAULT_PORT} was occupied; fallback to port ${ASSIGNED_PORT}."
        else
            log_info "Selected free port: ${C_BOLD}${ASSIGNED_PORT}${C_RESET}"
        fi
    fi
}

# ------------------------------------------------------------------------------
# URL Encoding (RFC 3986 compliant, safe='' encodes all characters including /)
# ------------------------------------------------------------------------------
url_encode() {
    local string="$1"
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import urllib.parse, sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "${string}"
    else
        # Pure bash fallback for simple urlencoding
        local length="${#string}"
        local encoded=""
        local c
        for (( i = 0; i < length; i++ )); do
            c="${string:i:1}"
            case "${c}" in
                [a-zA-Z0-9.~_-]) encoded+="${c}" ;;
                *) printf -v hex '%%%02X' "'${c}"
                   encoded+="${hex}" ;;
            esac
        done
        printf "%s" "${encoded}"
    fi
}

# ------------------------------------------------------------------------------
# Cleanup Handler (EXIT, INT, TERM)
# ------------------------------------------------------------------------------
cleanup() {
    local exit_status=$?

    # Prevent recursive cleanup
    if [[ ${CLEANUP_DONE} -eq 1 ]]; then
        return
    fi
    CLEANUP_DONE=1

    # Kill server background process if running
    if [[ -n "${SERVER_PID}" ]] && kill -0 "${SERVER_PID}" 2>/dev/null; then
        kill "${SERVER_PID}" 2>/dev/null || true
        # Wait up to 1 second for termination
        for _ in {1..10}; do
            if ! kill -0 "${SERVER_PID}" 2>/dev/null; then
                break
            fi
            sleep 0.1
        done
        # Force kill if still lingering
        if kill -0 "${SERVER_PID}" 2>/dev/null; then
            kill -9 "${SERVER_PID}" 2>/dev/null || true
        fi
    fi

    # Wipe temporary directory and log file
    if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
        rm -rf "${TMP_DIR}"
    fi

    # Report shutdown only if the server was successfully started
    if [[ ${SERVER_STARTED} -eq 1 ]]; then
        printf "\n"
        log_info "Server stopped, port ${C_BOLD}${ASSIGNED_PORT}${C_RESET} closed."
    fi

    exit "${exit_status}"
}

# ------------------------------------------------------------------------------
# HTTP Server Launcher
# ------------------------------------------------------------------------------
start_server() {
    local source_file="$1"
    local raw_filename
    raw_filename=$(basename -- "${source_file}")

    init_staging_dirs

    # Setup web document staging (token subdirectory or flat in WWW_DIR)
    local stage_dir="${WWW_DIR}"
    local target_relative_path="${raw_filename}"
    if [[ "${USE_TOKEN}" -eq 1 && -n "${TOKEN}" ]]; then
        stage_dir="${WWW_DIR}/${TOKEN}"
        mkdir -p "${stage_dir}"
        target_relative_path="${TOKEN}/${raw_filename}"
    fi

    local staged_file="${stage_dir}/${raw_filename}"
    local abs_source
    abs_source=$(cd "$(dirname -- "${source_file}")" && pwd)/$(basename -- "${source_file}")

    if [[ "${source_file}" != "${staged_file}" ]]; then
        if ! ln -s "${abs_source}" "${staged_file}" 2>/dev/null; then
            # Fallback to copy if symlink fails (e.g. cross-device boundaries)
            cp "${abs_source}" "${staged_file}"
        fi
    fi

    # Start server in background
    if command -v python3 >/dev/null 2>&1; then
        # Create Python server script in TMP_DIR (isolated from WWW_DIR)
        cat << 'PYEOF' > "${TMP_DIR}/server.py"
import http.server
import sys
import urllib.parse

host = sys.argv[1]
port = int(sys.argv[2])
target_subpath = sys.argv[3]

class TermDropHandler(http.server.SimpleHTTPRequestHandler):
    def send_response(self, code, message=None):
        self.last_status_code = code
        super().send_response(code, message)

    def log_message(self, format, *args):
        sys.stderr.write("%s - - [%s] %s\n" % (self.address_string(), self.log_date_time_string(), format % args))
        sys.stderr.flush()

    def do_GET(self):
        self.last_status_code = None
        # Decode URL path to accurately match filenames with spaces and special chars
        unquoted_path = urllib.parse.unquote(self.path)

        # Prevent root / favicon leaks and false positive completions
        if unquoted_path in ("/", "", "/favicon.ico"):
            self.send_error(404, "Not Found")
            return

        # Serve the requested file
        super().do_GET()

        # super().do_GET() finishes only after copyfile() completely flushes all bytes
        # Only emit completion if the status was 200/206 and matched target subpath
        if getattr(self, "last_status_code", None) in (200, 206):
            if target_subpath in unquoted_path or target_subpath in self.path:
                print("TERMDROP_COMPLETED", flush=True)

class ReusableServer(http.server.HTTPServer):
    allow_reuse_address = True

if __name__ == "__main__":
    server = ReusableServer((host, port), TermDropHandler)
    server.serve_forever()
PYEOF

        (
            cd "${WWW_DIR}"
            exec python3 -u "${TMP_DIR}/server.py" "${LOCAL_IP}" "${ASSIGNED_PORT}" "${target_relative_path}"
        ) > "${LOG_FILE}" 2>&1 &
        SERVER_PID=$!
    elif command -v nc >/dev/null 2>&1; then
        # Netcat one-shot HTTP fallback with portable listener arguments
        log_warn "Python3 not found; using netcat fallback HTTP server."

        local nc_listen=()
        if nc -h 2>&1 | grep -qi 'openbsd'; then
            nc_listen=("-l" "${ASSIGNED_PORT}")
        elif ( nc -l -p 0 </dev/null ) >/dev/null 2>&1; then
            nc_listen=("-l" "-p" "${ASSIGNED_PORT}")
        else
            nc_listen=("-l" "${ASSIGNED_PORT}")
        fi

        (
            while true; do
                {
                    printf "HTTP/1.1 200 OK\r\n"
                    printf "Content-Disposition: attachment; filename=\"%s\"\r\n" "${raw_filename}"
                    printf "Content-Type: application/octet-stream\r\n"
                    printf "Content-Length: %s\r\n" "$(wc -c < "${staged_file}")"
                    printf "Connection: close\r\n\r\n"
                    cat "${staged_file}"
                } | nc "${nc_listen[@]}" > /dev/null 2>&1 || break
                printf "TERMDROP_COMPLETED\n" >> "${LOG_FILE}"
                break
            done
        ) &
        SERVER_PID=$!
    else
        log_error "Neither python3 nor netcat is available to run HTTP server."
        exit 1
    fi

    # Verify background process launched successfully
    sleep 0.2
    if ! kill -0 "${SERVER_PID}" 2>/dev/null; then
        log_error "Failed to start HTTP server. Details from server log:"
        cat "${LOG_FILE}" >&2
        exit 1
    fi

    SERVER_STARTED=1
}

# ------------------------------------------------------------------------------
# QR Code & Terminal Display
# ------------------------------------------------------------------------------
display_qr_and_url() {
    local filename="$1"
    local encoded_name
    encoded_name=$(url_encode "${filename}")

    local drop_url
    if [[ "${USE_TOKEN}" -eq 1 && -n "${TOKEN}" ]]; then
        drop_url="http://${LOCAL_IP}:${ASSIGNED_PORT}/${TOKEN}/${encoded_name}"
    else
        drop_url="http://${LOCAL_IP}:${ASSIGNED_PORT}/${encoded_name}"
    fi

    printf "\n"
    printf '%bScan this QR code with your phone camera or QR scanner:%b\n\n' "${C_BOLD}" "${C_RESET}"

    # Render ANSI UTF-8 QR Code
    qrencode -t ANSIUTF8 "${drop_url}"

    printf '\n%bOr open this URL directly on your phone:%b\n' "${C_BOLD}" "${C_RESET}"
    printf '  %b%b%s%b\n\n' "${C_CYAN}" "${C_BOLD}" "${drop_url}" "${C_RESET}"
    log_info "Listening for incoming download (timeout: ${TIMEOUT}s)..."
    log_info "Press ${C_BOLD}Ctrl+C${C_RESET} anytime to cancel and close server."
}

# ------------------------------------------------------------------------------
# Monitor Download Activity & Timeout Loop
# ------------------------------------------------------------------------------
monitor_download() {
    local elapsed=0
    local filename="$1"

    while (( elapsed < TIMEOUT )); do
        # Check if download completed
        if [[ -f "${LOG_FILE}" ]] && grep -q "TERMDROP_COMPLETED" "${LOG_FILE}"; then
            sleep 0.5
            printf "\n"
            log_success "Download completed successfully for '${filename}'!"
            return 0
        fi

        # Check if the server process died unexpectedly
        if ! kill -0 "${SERVER_PID}" 2>/dev/null; then
            if [[ -f "${LOG_FILE}" ]] && grep -q "TERMDROP_COMPLETED" "${LOG_FILE}"; then
                printf "\n"
                log_success "Download completed successfully for '${filename}'!"
                return 0
            fi
            log_error "HTTP server process terminated unexpectedly."
            if [[ -f "${LOG_FILE}" ]]; then
                cat "${LOG_FILE}" >&2
            fi
            exit 1
        fi

        sleep 1
        elapsed=$(( elapsed + 1 ))
    done

    printf "\n"
    log_warn "Transfer timed out after ${TIMEOUT} seconds with no download detected."
    return 0
}

# ------------------------------------------------------------------------------
# Argument Parsing
# ------------------------------------------------------------------------------
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                show_help
                exit 0
                ;;
            -v|--version)
                show_version
                exit 0
                ;;
            -p|--port)
                if [[ -z "${2:-}" ]]; then
                    log_error "Option '$1' requires a port number argument."
                    exit 1
                fi
                CUSTOM_PORT="$2"
                shift 2
                ;;
            -t|--timeout)
                if [[ -z "${2:-}" ]] || ! [[ "$2" =~ ^[0-9]+$ ]] || (( $2 < 1 )); then
                    log_error "Option '$1' requires a positive integer representing seconds."
                    exit 1
                fi
                TIMEOUT="$2"
                shift 2
                ;;
            -a|--archive)
                FORCE_ARCHIVE=1
                shift
                ;;
            --no-token)
                USE_TOKEN=0
                shift
                ;;
            --)
                shift
                break
                ;;
            -*)
                log_error "Unrecognized option: '$1'"
                printf "Try 'termdrop --help' for usage instructions.\n" >&2
                exit 1
                ;;
            *)
                if [[ -z "${TARGET_FILE}" ]]; then
                    TARGET_FILE="$1"
                else
                    log_error "Multiple targets specified. TermDrop transfers one file or directory at a time."
                    printf "Already selected: '%s', extra argument: '%s'\n" "${TARGET_FILE}" "$1" >&2
                    exit 1
                fi
                shift
                ;;
        esac
    done

    if [[ -z "${TARGET_FILE}" ]]; then
        log_error "Missing required <FILE_OR_DIRECTORY> argument."
        printf "Usage: termdrop [OPTIONS] <FILE_OR_DIRECTORY>\n" >&2
        printf "Try 'termdrop --help' for help.\n" >&2
        exit 1
    fi
}

# ------------------------------------------------------------------------------
# Main Flow
# ------------------------------------------------------------------------------
main() {
    # Set up signal trap early for cleanup
    trap cleanup EXIT INT TERM

    parse_arguments "$@"

    print_banner
    check_dependencies

    # Generate token if enabled (default)
    if [[ "${USE_TOKEN}" -eq 1 ]]; then
        TOKEN=$(generate_token)
    fi

    validate_file "${TARGET_FILE}"
    detect_ip
    select_port
    print_security_note

    local filename
    filename=$(basename -- "${TARGET_FILE}")

    start_server "${TARGET_FILE}"
    display_qr_and_url "${filename}"
    monitor_download "${filename}"

    # Normal cleanup will trigger via trap on exit
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
