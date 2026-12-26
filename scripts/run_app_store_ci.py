#!/usr/bin/env python3
"""Use authorized Entrixy-only CI secrets temporarily; archive/export, never upload."""
import base64
import os
from pathlib import Path
import secrets
import shlex
import subprocess
import tempfile

NAMES = ['ENTRIXY_STORE_CERTIFICATE_P12_BASE64', 'ENTRIXY_STORE_CERTIFICATE_PASSWORD',
         'ENTRIXY_STORE_MAIN_PROFILE_BASE64', 'ENTRIXY_STORE_WIDGET_PROFILE_BASE64']


def quiet(*command):
    # Security may print its input values in diagnostics. Never forward output.
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode:
        raise RuntimeError('Signing preparation failed in ' + command[0] + ' (diagnostics suppressed)')
    return result.stdout


def main():
    if os.environ.get('GITHUB_ACTIONS') != 'true' or os.uname().sysname != 'Darwin':
        raise RuntimeError('This wrapper requires the authorized macOS GitHub runner')
    missing = [n for n in NAMES if not os.environ.get(n)]
    if missing:
        raise RuntimeError('Desktop must provision authorized Entrixy signing secrets: ' + ', '.join(missing))
    os.umask(0o077)
    original = shlex.split(quiet('security', 'list-keychains', '-d', 'user').decode())
    with tempfile.TemporaryDirectory(prefix='entrixy-store-', dir=os.environ['RUNNER_TEMP']) as folder:
        root = Path(folder)
        keychain = root / 'store.keychain-db'
        password = secrets.token_urlsafe(40)
        created = False
        try:
            quiet('security', 'create-keychain', '-p', password, str(keychain)); created = True
            quiet('security', 'set-keychain-settings', '-lut', '21600', str(keychain))
            quiet('security', 'unlock-keychain', '-p', password, str(keychain))
            files = {}
            for name in (NAMES[0], NAMES[2], NAMES[3]):
                file = root / name
                file.write_bytes(base64.b64decode(os.environ[name], validate=True))
                files[name] = file
            quiet('security', 'import', str(files[NAMES[0]]), '-k', str(keychain), '-P', os.environ[NAMES[1]],
                  '-T', '/usr/bin/codesign', '-T', '/usr/bin/security')
            quiet('security', 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s', '-k', password, str(keychain))
            quiet('security', 'list-keychains', '-d', 'user', '-s', *original, str(keychain))
            # The build child receives no certificate/password/profile environment values.
            child_env = {k:v for k,v in os.environ.items() if k not in NAMES}
            subprocess.run(['python3', 'scripts/archive_app_store.py', '--source-sha', os.environ['GITHUB_SHA'],
                            '--main-profile', str(files[NAMES[2]]), '--widget-profile', str(files[NAMES[3]])],
                           check=True, env=child_env)
        finally:
            quiet('security', 'list-keychains', '-d', 'user', '-s', *original)
            if created:
                quiet('security', 'delete-keychain', str(keychain))


if __name__ == '__main__':
    main()
