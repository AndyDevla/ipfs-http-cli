"""Run a temporary modular copy with fake credentials and mock curl only."""
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import shutil
import struct
import subprocess
import tempfile
import termios
import time

root = Path(__file__).resolve().parents[1]

with tempfile.TemporaryDirectory(prefix='http-ui-test-') as work:
    work = Path(work)
    site = work / 'app'
    site.mkdir()
    # Never copy/read the user's config.conf or execute the standalone version.
    shutil.copy(root / 'main.sh', site / 'main.sh')
    shutil.copytree(root / 'lib', site / 'lib')
    shutil.copytree(root / 'menus', site / 'menus')
    fake_config = ('IPFS_API_URL="https://mock.invalid"\n'
                   'IPFS_USER="fake-user"\nIPFS_PASS="fake password"\n')
    (site / 'config.conf').write_text(fake_config)
    bin_dir = work / 'bin'
    bin_dir.mkdir()
    calls = work / 'calls.jsonl'
    mock = bin_dir / 'curl'
    mock.write_text(r"""#!/usr/bin/env python3
import json, os, sys
from pathlib import Path

args = sys.argv[1:]
def value(option):
    return args[args.index(option) + 1]

assert 'fake password' not in ' '.join(args)
assert Path(value('--config')).read_text() == 'user = "fake-user:fake password"\n'
with open(os.environ['MOCK_CALLS'], 'a') as f:
    f.write(json.dumps(args) + '\n')
mode = os.environ.get('MOCK_RESPONSE', 'ok')
if mode == 'auth-error':
    Path(value('--dump-header')).write_text('HTTP/1.1 401 Unauthorized\n\n')
    Path(value('--output')).write_text(json.dumps({'Message': 'fake password was rejected'}))
    print('401', end='')
    sys.exit(0)
if mode == 'stream-error':
    Path(value('--dump-header')).write_text(
        'HTTP/1.1 200 OK\nContent-Type: application/vnd.ipld.car\n\nX-Stream-Error: stream stopped\n'
    )
    Path(value('--output')).write_bytes(b'partial CAR')
    print('200', end='')
    sys.exit(0)
Path(value('--dump-header')).write_text('HTTP/1.1 200 OK\nContent-Type: application/json\n\n')
Path(value('--output')).write_text(json.dumps({
    'ID': 'MockNodeID', 'Version': '0.43.1', 'Ref': 'MOCK-CID',
    'Rows': ['ROW-%02d' % i for i in range(1, 61)], 'Last': 'END-OF-OUTPUT',
    'Entries': [{'Name': 'test folder', 'Type': 1, 'Size': 0}],
}))
print('200', end='')
""")
    mock.chmod(0o700)

    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 24, 80, 0, 0))
    process = subprocess.Popen(['bash', str(site / 'main.sh')], cwd=work,
        stdin=slave, stdout=slave, stderr=slave, start_new_session=True,
        env=dict(os.environ, TERM='xterm', MENU_MODE='', NO_COLOR='', TMPDIR=str(work),
                 MOCK_CALLS=str(calls), PATH=str(bin_dir) + ':' + os.environ['PATH']))
    os.close(slave)

    def wait_for(marker, timeout=6):
        data = bytearray()
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                data.extend(os.read(master, 65536))
            if marker in data:
                while select.select([master], [], [], 0.1)[0]:
                    data.extend(os.read(master, 65536))
                return data
        raise AssertionError((marker, data))

    def menu():
        return wait_for(b'Esc back/exit')

    try:
        first = menu()
        assert b'IPFS HTTP CLI' in first and b'fake password' not in first
        assert b'\x1b[?1049h' in first
        assert not select.select([master], [], [], 1.3)[0], 'Idle menu redraw'
        # Visit and cancel every submenu, including the custom text form.
        for key, title in [(b'1', b'Node Information'), (b'2', b'Files'),
                           (b'3', b'MFS - Mutable File System'), (b'4', b'Pins'),
                           (b'5', b'Network / Swarm'), (b'6', b'Repository'),
                           (b'7', b'IPNS / Keys')]:
            os.write(master, key)
            screen = menu()
            assert title in screen
            if key == b'2':
                for label in (b'Add file to IPFS and MFS', b'Add directory to IPFS and MFS',
                              b'Download from MFS to local'):
                    assert label not in screen
                for row in (b'1)     Upload file to IPFS only', b'2)     Upload directory to IPFS only',
                            b'6)     Download content by CID', b'10)     Export CAR', b'11)     Import CAR'):
                    assert row in screen
            os.write(master, b'\x1b')
            assert b'IPFS HTTP CLI' in menu()
        os.write(master, b'8')
        wait_for(b'api/v0/ >')
        os.write(master, b'\x1b')
        menu()
        assert len(calls.read_text().splitlines()) == 2, 'Entering/cancelling a menu sent an HTTP request'

        # Keep the existing GC confirmation and reject it without a request.
        os.write(master, b'6')
        menu()
        os.write(master, b'2')
        wait_for(b'[ No ]')
        os.write(master, b'\x1b')
        wait_for(b'Q / Esc back')
        os.write(master, b'q')
        menu()
        os.write(master, b'\x1b')
        menu()
        assert len(calls.read_text().splitlines()) == 2, 'Rejecting GC sent an HTTP request'

        os.write(master, b'1')
        menu()
        expected = ['https://mock.invalid/api/v0/id', 'https://mock.invalid/api/v0/version']
        for key, endpoint in [(b'1', 'id'), (b'2', 'version'), (b'3', 'repo/stat?human=true'),
                              (b'5', 'stats/bitswap?verbose=true&human=true'),
                              (b'6', 'diag/sys'), (b'7', 'diag/cmds')]:
            os.write(master, key)
            view = wait_for(b'Q / Esc back')
            assert b'MockNodeID' in view
            assert not select.select([master], [], [], 1.2)[0], 'Result redraw/disappearance'
            if key == b'1':
                os.write(master, b'\x1b[F')
                wait_for(b'END-OF-OUTPUT')
                fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', 18, 70, 0, 0))
                wait_for(b'\x1b[2J')
                os.write(master, b'\x1b[H')
                wait_for(b'MockNodeID')
            os.write(master, b'q')
            menu()
            expected.append('https://mock.invalid/api/v0/' + endpoint)
        os.write(master, b'\x1b')
        menu()
        for top, option, endpoint in [(b'5', b'1', 'swarm/peers'),
                                      (b'5', b'2', 'swarm/addrs/local'),
                                      (b'5', b'8', 'bootstrap/list'),
                                      (b'6', b'1', 'repo/stat?human=true'),
                                      (b'6', b'4', 'refs/local')]:
            os.write(master, top)
            menu()
            os.write(master, option)
            wait_for(b'Q / Esc back')
            os.write(master, b'q')
            menu()
            expected.append('https://mock.invalid/api/v0/' + endpoint)
            os.write(master, b'\x1b')
            menu()

        os.write(master, b'4')
        menu()
        os.write(master, b'1')
        menu()  # Pin type chooser.
        os.write(master, b'\n')
        wait_for(b'Q / Esc back')
        os.write(master, b'q')
        menu()
        os.write(master, b'3')
        wait_for(b'CID to unpin:')
        os.write(master, b'TestCID\n')
        wait_for(b'[ No ]')
        os.write(master, b'\x1b')
        menu()
        os.write(master, b'\x1b')
        menu()
        expected.append('https://mock.invalid/api/v0/pin/ls')
        os.write(master, b'7')
        menu()
        os.write(master, b'3')
        wait_for(b'Q / Esc back')
        os.write(master, b'q')
        menu()
        expected.append('https://mock.invalid/api/v0/key/ls')
        os.write(master, b'\x1b')
        menu()
        os.write(master, b'8')
        wait_for(b'api/v0/ >')
        os.write(master, b'id\n')
        result = wait_for(b'Q / Esc back')
        assert b'RPC Result' in result and b'MockNodeID' in result
        expected.append('https://mock.invalid/api/v0/id')
        os.write(master, b'q')
        wait_for(b'api/v0/ >')
        os.write(master, b'0\n')
        menu()
        os.write(master, b'7')
        menu()
        os.write(master, b'1')
        picker = wait_for(b'S select folder')
        assert b'Select mfs (any)' in picker and b'test\\ folder' in picker
        os.write(master, b'\x1b')
        menu()
        expected.append('https://mock.invalid/api/v0/files/ls?arg=/&long=true')
        os.write(master, b'\x1b')
        menu()
        os.write(master, b'\x1b')
        process.wait(timeout=5)
        assert process.returncode == 0
        requests = [json.loads(line) for line in calls.read_text().splitlines()]
        assert [args[-1] for args in requests] == expected, requests
        for args in requests:
            assert args[args.index('--request') + 1] == 'POST'
            assert 'fake password' not in ' '.join(args)
        assert (site / 'config.conf').read_text() == fake_config
        assert ((site / 'config.conf').stat().st_mode & 0o777) == 0o600
        assert not list(work.glob('ipfs-result.*'))
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)

    mock_env = dict(os.environ, MOCK_CALLS=str(calls), TMPDIR=str(work),
                    PATH=str(bin_dir) + ':' + os.environ['PATH'])
    rejected = subprocess.run(
        ['bash', str(site / 'main.sh'), 'status'], cwd=work, text=True, capture_output=True,
        env=dict(mock_env, MOCK_RESPONSE='auth-error'), timeout=5,
    )
    assert rejected.returncode == 1 and not rejected.stdout
    assert 'HTTP 401' in rejected.stderr and 'fake password' not in rejected.stderr

    car = work / 'unfinished.car'
    failed_export = subprocess.run(
        ['bash', '-c', '''
source "$1/lib/api.sh"
source "$1/lib/config.sh"
source "$1/lib/transfers.sh"
CONFIG_FILE="$1/config.conf"
load_config default && rpc_export_car fake-cid "$2"
''', 'test', str(site), str(car)],
        cwd=work, text=True, capture_output=True, timeout=5,
        env=dict(mock_env, MOCK_RESPONSE='stream-error'),
    )
    assert failed_export.returncode == 1 and not car.exists()
    assert 'error during the response stream' in failed_export.stderr
    assert not list(work.glob('.ipfs-car.*'))
print('OK: modular HTTP menus, no requests on cancel, persistent results, paging, resize and checked HTTP status and private credentials.')
