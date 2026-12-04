[![Build Status](https://travis-ci.org/joemccann/dillinger.svg?branch=master)]([https://github.com/AndyDevla/ipfs-http-cli])

# IPFS HTTP CLI 🖥️

**This utility is an interactive front-end for the Kubo HTTP RPC API.** Run `./main.sh` from the project root (ensure it is executable) and navigate the menus to invoke node, files, MFS, pins, network/swarm, repo, IPNS, or ad-hoc RPC commands.

```text
                  IPFS HTTP CLI
  default | Kubo <version> | https://rpc.example.org

  9) Local -> MFS Explorer
  1) Node information
  2) Files / CID tools
  3) MFS tools
  4) Pins
  5) Network / Swarm
  6) Repository and GC
  7) IPNS and keys
  8) Custom command
  P) Connection profiles

  0) Exit
```

## Configuration

- Define `IPFS_API_URL`, `IPFS_USER`, and `IPFS_PASS` in `config.conf` sitting next to `main.sh`. The script insists all three are present and non-empty.
- If `config.conf` is missing, the startup menu prompts for domain/user/password and automatically prepends `https://` to the host unless you already include a scheme.
- The modular CLI reads existing literal assignments as data and sets the
  file to owner-only permissions. The default file keeps its assignment
  format. Named profiles use JSON.
- Make sure the IPFS HTTP RPC endpoint is exposed with TLS+Basic Auth before pointing this tool at it.
- You can automatically configure secure HTTP RPC on the host using the `Gateway` option here https://github.com/AndyDevla/ipfs-manager-cli
- If you prefer to do it manually, you can check here https://docs.ipfs.tech/how-to/kubo-rpc-tls-auth/

Press **P** from the main menu to switch profiles (**1**), add a profile
(**2**), check the current connection (**3**), or set its sharing gateway
(**4**). The credentials form accepts a URL or domain, username and password.
Enter accepts a field and Esc cancels the form in interactive mode.
Password input is hidden.
Named profiles are stored under `${XDG_CONFIG_HOME:-$HOME/.config}/ipfs-http-cli/profiles`.
Choose **Set sharing gateway** to give the active profile an optional HTTPS
gateway, including the default profile. This is separate from the RPC URL.
An interactive session checks node identity and version at startup and when
switching profile. If the check fails, the menu shows **Unverified** and you
can change profiles or retry. The check uses two read-only requests.

### JSON commands for scripts

```bash
bash main.sh status
bash main.sh --profile office mfs ls /documents
bash main.sh mfs stat '/documents/notes.txt'
bash main.sh pins archive
```

Commands write JSON to stdout and errors to stderr. Exit codes are `0` for
success, `1` for configuration or RPC failure, and `2` for invalid arguments.
The Pins menu supports optional pin names and filtering by name.

  ## 🚀 Installation & Usage

### One-Liner Shell Command

Download the repository and automatically run `main.sh`

```bash
curl -sSL https://github.com/AndyDevla/ipfs-http-cli/archive/refs/heads/main.tar.gz | tar xz && cd ipfs-http-cli-main && chmod +x main.sh && ./main.sh
```

### Online Execution (Alpha)

Run an **standalone** version of **ipfs-manager-cli** directly from GitHub without manual cloning:

```bash
bash <(wget -qO- https://raw.githubusercontent.com/AndyDevla/ipfs-http-cli/refs/heads/main/main-standalone.sh)
```
#### or try
```bash
bash <(curl -sSL https://raw.githubusercontent.com/AndyDevla/ipfs-http-cli/refs/heads/main/main-standalone.sh)
```

### Local Setup

Clone the repository for persistent access and development:

```bash
git clone https://github.com/AndyDevla/ipfs-http-cli.git
cd ipfs-http-cli
chmod +x main.sh
./main.sh
```

## Structure

### Modular interface

The modular version reuses the Bash UI from IPFS Manager CLI: arrow-key menus,
centered colored titles, explicit sensitive-action markers, and a persistent
result viewer. No Kubo binary or `dialog` is required. Use arrows (or J/K) and
Enter to select, numeric/letter shortcuts to jump, and Escape to go back.
Type both digits together for shortcuts 10 and 11. `MENU_MODE=numeric` forces
the text menu; non-interactive/incompatible terminals fall back automatically.
`NO_COLOR=1` disables colors while retaining reverse-video selection.

The single-panel picker is used when an action needs one local or MFS path.
Use the arrows to select an entry, Enter to open a directory or choose a file,
Backspace to go to the parent, S to choose the current folder, P to enter an
absolute path, and Esc to cancel. The picker supports line input with
`MENU_MODE=numeric` or `MFS_BROWSER_MODE=numeric`.

Open **Custom command** (**8**) and type an endpoint relative to `/api/v0/`,
such as `id` or `files/stat?arg=/self`. Enter runs the command. Esc or `0`
returns to the menu. Confirmations for operations such as removing a pin,
deleting an IPNS key or running garbage collection default to **No**.
Use Left/Right to choose and Enter to confirm, or Esc to cancel.

Finite node, network, repository, pin and IPNS queries, CID links/DAG statistics
and MFS path information use the result viewer. Q/Escape returns, arrows and
Page Up/Down scroll, and Home/End jump to the beginning/end. Resizing rewraps
the saved output without repeating the request. Temporary result files use
restrictive permissions and are removed on exit. Idle panels do not redraw.

### Local / MFS Explorer

Open the explorer with Enter or `9` from the main menu. **Local** starts in
your home directory and **MFS** opens at the root of the configured node.

Use the explorer to add local files or folders to MFS and download MFS entries.
Open the destination folder in the other panel, select an item in the source
panel, and press **C**. To pin an upload, select it in MFS and choose
**X → Add pin**. **Files / CID tools** still offers IPFS-only uploads and
**6. Download content by CID**.

| Keys | Action |
| --- | --- |
| Tab, arrows, Enter, Backspace | Change panels, navigate entries, open a folder, go to its parent |
| F, N/T/Z, S, R | Filter names, sort by name/type/size, reverse sorting, refresh |
| Space, A, V, U | Mark the current entry, mark visible entries, invert visible marks, clear marks |
| C, M, D | Copy to the other panel, move to the other panel, delete from the current panel |
| W | Switch between Local / MFS and MFS / MFS |
| X | Open actions for the highlighted MFS item |
| B, E | Create a folder in the current panel, rename the selected file or folder |
| I, P, Y | Show entry details, preview UTF-8 text (up to 8 KiB), copy an MFS CID |
| Q / Escape | Return or stop a batch after the current entry |

Marked actions include entries hidden by a filter. Moves and deletions require
confirmation. Transfers refuse existing destinations, and a move removes the
source only after confirming the copy. Local links can be removed as links.
Transfers reject links or special entries inside a folder to avoid silent
omissions. MFS deletion removes a reference and does not run garbage collection.
Folder creation and rename accept a single name within the open directory.
On MFS, rename creates and verifies the new reference before removing the old
one. If removal cannot be confirmed, refresh the panel to see which names remain.

In **MFS / MFS**, both panes point to the active profile's Kubo node. Open
different folders and use C or M to copy or move references inside that node.
Marked items work with C, M, and D as in Local / MFS. Each mode remembers its
two paths while the explorer stays open. Changing modes clears marks so an
action in one mode cannot use a selection from the other.

The **X** menu acts on one MFS entry. It offers sharing, IPNS publishing,
CID copying, inspection, pin actions, download, CAR export, rename, and
deletion. Share a fixed CID or select an IPNS key that resolves to this
content. If you set an HTTPS gateway, the share menu offers it first with a
native link as an alternative. Sharing constructs a link without checking
whether another person can access it.

For publishing, choose an existing key or create one. The explorer displays
the current destination and checks it again after confirmation. If the current
destination cannot be verified, it stops. A published IPNS name points at the
selected CID and can be updated by publishing a newer CID.

Set `MFS_BROWSER_MODE=numeric` or `MENU_MODE=numeric` for line input. The
numeric explorer accepts commands such as `L 1`, `M ..`, `C L 1` and
`F M photo`. Use `MK M` to create an MFS folder or `RN L 2` to rename
Local entry 2. It handles one entry per action.
`I M 2`, `P L 2`, and `Y M 2` show details, preview, and CID respectively.
`W` switches modes and `X M 2` opens actions for entry 2 in the right pane.
Copying a CID uses an available clipboard utility and falls back to a view
for manual copying. Text preview requires Python 3.

The explorer uses Kubo RPC `files/ls`, `files/stat`, multipart `add`,
`files/cp`, `get`, `files/rm` and `files/mkdir`. Downloads require Python 3 to validate and
extract the TAR in a private directory before moving the result into place.
The Files menu uses the same checked transport and staging. Downloads and
CAR exports refuse existing destinations. A timed-out mutation may already
have reached Kubo, so inspect the node before retrying it.
Uploads and downloads use a 3,600 second deadline by default. Set
`IPFS_HTTP_TRANSFER_TIMEOUT` to a positive number of seconds to adjust it.

### Import and export CAR files

A CAR archive preserves the content blocks and root CID for import into Kubo.
In **Files / CID tools**, use **10. Export CAR** with a root CID, or choose
**X → Export CAR** on an MFS entry. To restore the content, select the profile
for the destination node and choose **11. Import CAR**. Enter the local path
to the `.car` file and copy the root CID from the result.

To make the imported content visible in the explorer, choose **MFS tools →
3. Copy CID to MFS**, select the `/ipfs/` prefix, and paste the root CID.
Choose **File** or **Directory**, open the destination folder, press **S**,
and enter the name to use in MFS.

### UI tests (no real node required)

```bash
bash tests/ui-test.sh
python3 tests/menu-terminal-test.py
python3 tests/http-ui-test.py
bash tests/mfs-actions-test.sh
```

Terminal integration tests use Python 3's standard library, a temporary modular
copy, fake credentials and mock `curl`. They do not read your `config.conf`,
contact your node, execute the standalone version or require Kubo.

With Kubo installed, run `python3 tests/kubo-integration-test.py` to exercise
the client against an offline daemon in a disposable repo. This test needs
permission to listen on localhost.

- `main.sh` is the orchestrator: it loads the shared helpers, provides UI utilities, and drives the main menu.
- `lib/` holds reusable helpers (`config.sh`, `api.sh`).
- `menus/` contains each thematic menu in its own file so you can add new sections or subcommands without inflating the entrypoint.

The script is organized into functional modules to ensure a clean and scalable architecture:
  ```text
├── config.conf
├── lib
│   ├── api.sh
│   └── config.sh
├── main.sh
├── menus
│   ├── menu_custom.sh
│   ├── menu_files.sh
│   ├── menu_ipns.sh
│   ├── menu_mfs.sh
│   ├── menu_network.sh
│   ├── menu_node.sh
│   ├── menu_pins.sh
│   └── menu_repo.sh
├── main-standalone.sh
└── README.md
```

## Dependencies

- It is not required to have the IPFS `kubo` binary installed on the computer, since all commands are sent via `curl`. More info here https://docs.ipfs.tech/reference/kubo/rpc/
- `curl`, `jq`, `find`, `tar`, `mktemp`, and standard POSIX shell utilities. `jq` prettifies JSON responses and `curl` calls every `/api/v0/...` endpoint.

## Future modularization

- Each menu lives under `menus/`, so adding a new capability simply means dropping a new `menu_<name>.sh` that exposes `menu_<name>` and sourcing it from `main.sh`.
- Shared helpers live in `lib/`; any future batch command or non-interactive script can reuse `load_config` and `api` to stay consistent with authentication and encoding logic.

⚖️ License
This project is licensed under the GNU General Public License v3.0. You are free to copy, modify, and distribute this software as long as the same license is maintained.

Developed by AndyDevla 🚀
