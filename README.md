# TermDrop

Transfer a file or directory from a Linux terminal to a smartphone over the same local Wi-Fi/LAN network using a terminal-rendered QR code—no cloud services, no phone app required, and automatic cleanup on completion, timeout, or `Ctrl+C`.

## Features

- **Route-aware IPv4 detection:** Queries the kernel routing table (`ip route get`) to pick the active local IPv4 address.
- **One-time path token by default:** Generates a random URL token to reduce accidental or unauthorized pulls on shared networks (disable with `--no-token`).
- **Automatic directory archiving:** Packs directories into `.tar.gz` automatically—or force compression on any target with `-a` / `--archive`.
- **Sandboxed staging & clean teardown:** Stages only the target payload in a private `0700` temporary directory and removes all temp files and background processes via a `trap` handler.
- **Smart port & server handling:** Picks the first free port in `8000–8100` (or uses `-p <PORT>`), uses Python's `http.server` with completion tracking, and includes a `netcat` fallback.

## Dependencies

- **Required:** `qrencode`, `iproute2` (`ip`), `tar`, and `python3` (or `nc`)
- **Testing & linting:** `curl`, `cmp`, `shellcheck`

### Ubuntu / Debian / Kali
```bash
sudo apt update && sudo apt install -y qrencode python3 iproute2 tar curl shellcheck

##Arch Linux
sudo pacman -S qrencode python iproute2 tar curl shellcheck

##Installation
git clone <your-repo-url>
cd termdrop
chmod +x install.sh termdrop.sh tests/test_termdrop.sh
./install.sh
./install.sh installs termdrop to ~/.local/bin/termdrop. If ~/.local/bin is not in your PATH, add this to ~/.bashrc or ~/.zshrc:

#Bash 
export PATH="$HOME/.local/bin:$PATH"

##Usage
(Bash)
termdrop [OPTIONS] <FILE_OR_DIRECTORY>

Options
-p, --port <PORT> — Custom listening port (1024–65535; default tries 8000–8100)

-t, --timeout <SECONDS> — Auto-stop timeout in seconds (default: 120)

-a, --archive — Force compression of target into a .tar.gz archive

--no-token — Disable the random one-time URL token

-h, --help — Show help message

-v, --version — Show version info



##Examples
Bash
termdrop notes.pdf
termdrop project_src/
termdrop -a build.log
termdrop -p 8080 -t 60 "lab report.docx"
termdrop --no-token quick_share.txt
---



##Networking & VirtualBox Notes
Both devices must be on the same reachable local network. If a network isolates wireless clients, try a mobile hotspot.
If running inside VirtualBox, use a Bridged Adapter rather than NAT so your phone can reach the VM's subnet.

##Testing & Static Analysis
Bash
./tests/test_termdrop.sh
shellcheck -s bash termdrop.sh install.sh tests/test_termdrop.sh


