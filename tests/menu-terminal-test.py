"""Exercise 10/11 shortcuts, arrows, Escape and NO_COLOR without API calls."""
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='http-menu-') as work:
    script = Path(work) / 'test.sh'
    script.write_text('''
source "$ROOT/lib/menu.sh"
ui_menu_select 'Test Menu' 1 Context 1 Query '!2' Sensitive 10 Export 11 Import 0 Back || exit 1
printf '\\nRESULT=%s\\n' "$MENU_SELECTED"
''')
    for keys, expected, no_color in [(b'10', '10', False), (b'11', '11', False),
                                    (b'\x1b[B\n', '2', False), (b'\x1b', '0', False),
                                    (b'1\x1b', '0', False), (b'\n', '1', True)]:
        master, slave = pty.openpty()
        process = subprocess.Popen(['bash', str(script)], stdin=slave, stdout=slave,
            stderr=slave, env=dict(os.environ, ROOT=str(root), TERM='xterm', MENU_MODE='',
                                  NO_COLOR='1' if no_color else ''))
        os.close(slave)
        data = bytearray()
        sent = False
        deadline = time.monotonic() + 5
        try:
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.1)[0]:
                    try:
                        data.extend(os.read(master, 65536))
                    except OSError:
                        break
                if not sent and b'Esc back/exit' in data:
                    os.write(master, keys)
                    sent = True
                if ('RESULT=' + expected).encode() in data:
                    break
            process.wait(timeout=3)
            assert process.returncode == 0 and ('RESULT=' + expected).encode() in data
            assert b'[!]' in data
            assert (b'\x1b[1;37;44m' in data) == (not no_color)
            assert data.count(b'\x1b[?1049h') == data.count(b'\x1b[?1049l') == 1
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
print('OK: 10/11 shortcuts, arrows, Escape, color fallback and terminal restoration.')
