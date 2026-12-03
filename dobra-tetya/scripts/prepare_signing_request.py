#!/usr/bin/env python3
"""Prepare an encrypted private key + public CSR without a Mac or Apple login."""
import argparse
import os
from pathlib import Path
import secrets
import subprocess


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('private_directory')
    args = parser.parse_args()
    target = Path(args.private_directory).resolve()
    repo = Path(__file__).resolve().parents[1]
    if target.is_relative_to(repo) or '/public_html' in str(target):
        raise SystemExit('Signing material must be outside the repository and webroot')
    target.mkdir(parents=True, exist_ok=True, mode=0o700)
    names = ['distribution-key.pem', 'key-password.txt', 'distribution.certSigningRequest']
    if any((target / name).exists() for name in names):
        raise SystemExit('Signing request already exists; refusing to replace its key')
    old_umask = os.umask(0o077)
    try:
        password = target / names[1]
        password.write_text(secrets.token_urlsafe(48))
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048',
                        '-aes-256-cbc', '-pass', 'file:' + str(password),
                        '-out', str(target / names[0])], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(['openssl', 'req', '-new', '-sha256', '-key', str(target / names[0]),
                        '-passin', 'file:' + str(password), '-subj', '/CN=Dobra Tetya iOS Distribution',
                        '-out', str(target / names[2])], check=True)
        subprocess.run(['openssl', 'req', '-in', str(target / names[2]), '-verify', '-noout'], check=True)
    finally:
        os.umask(old_umask)
    print('Encrypted signing key and public CSR prepared outside Git/webroot. No Apple certificate issued.')
