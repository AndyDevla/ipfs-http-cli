"""Exercise the modular client against a disposable offline Kubo daemon."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]
SCENARIO = r"""
set -euo pipefail
source "$APP_ROOT/lib/api.sh"
source "$APP_ROOT/lib/config.sh"
source "$APP_ROOT/lib/transfers.sh"
source "$APP_ROOT/lib/dual-pane-ui.sh"
source "$APP_ROOT/lib/explorer-details.sh"
CONFIG_FILE="$CHECK_DIR/config.conf"
load_config isolated
mkdir "$CHECK_DIR/local" "$CHECK_DIR/out"
file="$CHECK_DIR/local/nota con espacio.txt"
printf 'hola ñ\n' > "$file"
cid=$(rpc_add_path "$file" 0 "$ADD_DEFAULTS")
wrapped=$(rpc_add_path "$file" 0 "$ADD_DEFAULTS&wrap-with-directory=true&only-hash=true")
[[ -n "$wrapped" && "$wrapped" != "$cid" ]]
dual_rpc_mkdir /demo
dual_rpc_copy "$cid" '/demo/nota con espacio.txt' 0
dual_rpc_move '/demo/nota con espacio.txt' /demo/renombrado.txt
dual_rpc_list /demo | jq -e '.Entries | length == 1 and .[0].Name == "renombrado.txt"' >/dev/null

destination="$CHECK_DIR/out/descarga.txt"
rpc_download_to "/ipfs/$cid" "$destination" "$cid" 0 "$(stat -c '%s' "$file")"
cmp "$file" "$destination"
if rpc_download_to "/ipfs/$cid" "$destination" "$cid" 0 0; then exit 1; fi
cmp "$file" "$destination"
car="$CHECK_DIR/out/documento.car"
rpc_export_car "$cid" "$car"
rpc_import_car "$car" >/dev/null
api_json "pin/add?arg=$cid&name=example" >/dev/null
api_json 'pin/ls?names=true&name=example' |
  jq -e --arg cid "$cid" '.Keys[$cid].Name == "example"' >/dev/null
details=$(explorer_mfs_details /demo/renombrado.txt)
[[ "$details" == *'Pin: recursive'* ]]
[[ $(explorer_preview mfs /demo/renombrado.txt) == 'hola ñ' ]]

dir='directorio con espacios'
mkdir "$CHECK_DIR/local/$dir"
cp "$file" "$CHECK_DIR/local/$dir/nota ñ.txt"
dual_panel_transfer_entry cp local "${file##*/}" 0 "$CHECK_DIR/local" /demo
dual_panel_transfer_entry cp local "$dir" 1 "$CHECK_DIR/local" /demo
dual_panel_transfer_entry cp mfs "${file##*/}" 0 "$CHECK_DIR/out" /demo
dual_panel_transfer_entry cp mfs "$dir" 1 "$CHECK_DIR/out" /demo
cmp "$file" "$CHECK_DIR/out/${file##*/}"
cmp "$file" "$CHECK_DIR/out/$dir/nota ñ.txt"
if dual_rpc_move /demo/renombrado.txt "/demo/$dir"; then exit 1; fi
dual_rpc_remove /demo 1
"""


def main():
    with tempfile.TemporaryDirectory(prefix="ipfs-http-check-") as folder:
        work = Path(folder)
        env = dict(
            os.environ,
            IPFS_PATH=str(work / "repo"),
            XDG_CONFIG_HOME=str(work / "config"),
            TMPDIR=folder,
            APP_ROOT=str(ROOT),
            CHECK_DIR=folder,
        )

        def ipfs(*args):
            subprocess.run(["ipfs", *args], env=env, stdout=subprocess.DEVNULL, check=True)

        ipfs("init", "--empty-repo")
        ipfs("config", "--json", "AutoConf.Enabled", "false")
        ipfs("config", "--json", "Bootstrap", "[]")
        ipfs("config", "--json", "DNS.Resolvers", "{}")
        ipfs("config", "--json", "Routing.DelegatedRouters", "[]")
        ipfs("config", "--json", "Ipns.DelegatedPublishers", "[]")
        ipfs("config", "Addresses.API", "/ip4/127.0.0.1/tcp/0")
        ipfs("config", "Addresses.Gateway", "/ip4/127.0.0.1/tcp/0")
        log_path = work / "daemon.log"
        with log_path.open("w") as log:
            daemon = subprocess.Popen(
                ["ipfs", "daemon", "--offline"], env=env, stdout=log, stderr=subprocess.STDOUT
            )
        try:
            address_file = work / "repo/api"
            for _ in range(150):
                if address_file.is_file() and address_file.stat().st_size:
                    break
                if daemon.poll() is not None:
                    raise RuntimeError(log_path.read_text())
                time.sleep(0.1)
            else:
                raise RuntimeError("Kubo did not start:\n" + log_path.read_text())

            port = address_file.read_text().strip().split("/")[-1]
            profiles = work / "config/ipfs-http-cli/profiles"
            profiles.mkdir(parents=True)
            (profiles / "isolated.conf").write_text(json.dumps({
                "IPFS_API_URL": f"http://127.0.0.1:{port}",
                "IPFS_USER": "fixture-user",
                "IPFS_PASS": "fixture-password",
            }))
            reply = subprocess.check_output(
                ["bash", str(ROOT / "main.sh"), "--profile", "isolated", "status"],
                env=env,
                text=True,
            )
            status = json.loads(reply)
            assert status["id"] and status["version"]
            subprocess.run(["bash", "-s"], env=env, check=True, input=SCENARIO, text=True)
        finally:
            if daemon.poll() is None:
                daemon.terminate()
                try:
                    daemon.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    daemon.kill()
                    daemon.wait()

    print(f"OK: Kubo {status['version']}, profiles, dual-pane copies, CAR, named pins, and preview.")


if __name__ == "__main__":
    main()
