#!/usr/bin/env python3
"""Manual trusted-runner distribution build. No upload without --upload.

Signing inputs are environment secrets. Never print subprocess arguments on
failure: keychain and p12 passwords may be arguments to Apple's security tool.
The private material and temporary keychain are cleaned even on build failure.
"""
import argparse
import base64
import datetime
import hashlib
import json
import os
import plistlib
import re
import secrets
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from check_apple_toolchain import verify

BUNDLE = 'ru.tyotya.nanny.ios'


def run(args, *, capture=False, env=None):
    result = subprocess.run(args, text=True, env=env, stdout=subprocess.PIPE if capture else None,
                            stderr=subprocess.PIPE if capture else None)
    if result.returncode:
        raise RuntimeError('Release command failed: ' + Path(args[0]).name)
    return result.stdout.strip() if capture else None


def decode_secret(name, target):
    raw = os.environ.get(name, '')
    if not raw:
        raise RuntimeError('Missing secret: ' + name)
    try:
        data = base64.b64decode(''.join(raw.split()), validate=True)
    except ValueError:
        raise RuntimeError('Invalid base64 secret: ' + name) from None
    target.write_bytes(data)
    target.chmod(0o600)
    return target


def validate_profile(profile, team, now=None):
    now = now or datetime.datetime.now(datetime.timezone.utc)
    expiration = profile.get('ExpirationDate')
    if not isinstance(expiration, datetime.datetime):
        raise RuntimeError('Provisioning expiration missing')
    if expiration.replace(tzinfo=datetime.timezone.utc) <= now:
        raise RuntimeError('Provisioning profile expired')
    entitlements = profile.get('Entitlements', {})
    prefixes = profile.get('ApplicationIdentifierPrefix', [])
    if team not in profile.get('TeamIdentifier', []):
        raise RuntimeError('Provisioning Team ID mismatch')
    if not any(entitlements.get('application-identifier') == p + '.' + BUNDLE for p in prefixes):
        raise RuntimeError('Exact app Bundle ID is not present in profile')
    if entitlements.get('get-task-allow') or profile.get('ProvisionedDevices') or profile.get('ProvisionsAllDevices'):
        raise RuntimeError('An App Store distribution profile is required')
    if entitlements.get('aps-environment') != 'production':
        raise RuntimeError('Profile does not enable production APNs')
    uuid = profile.get('UUID', '')
    if not re.fullmatch(r'[0-9A-Fa-f-]{36}', uuid):
        raise RuntimeError('Invalid profile UUID')
    if not profile.get('DeveloperCertificates'):
        raise RuntimeError('Profile has no distribution certificate')
    return uuid


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--build-number', required=True)
    parser.add_argument('--upload', action='store_true')
    args = parser.parse_args()
    if not re.fullmatch(r'[1-9][0-9]{0,8}', args.build_number):
        raise RuntimeError('Build number must be a positive integer, up to nine digits')
    team = os.environ.get('IOS_TEAM_ID', '')
    if not re.fullmatch(r'[A-Z0-9]{10}', team):
        raise RuntimeError('IOS_TEAM_ID is required')
    verify(run(['xcodebuild', '-version'], capture=True),
           run(['xcrun', '--sdk', 'iphoneos', '--show-sdk-version'], capture=True))
    with tempfile.TemporaryDirectory(prefix='tyotya-distribution-') as temporary:
        private = Path(temporary)
        p12 = decode_secret('IOS_DISTRIBUTION_P12_BASE64', private / 'distribution.p12')
        mobile = decode_secret('IOS_PROVISIONING_PROFILE_BASE64', private / 'profile.mobileprovision')
        firebase = decode_secret('IOS_FIREBASE_PLIST_BASE64', private / 'GoogleService-Info.plist')
        with firebase.open('rb') as file:
            config = plistlib.load(file)
        if config.get('BUNDLE_ID') != BUNDLE or config.get('PROJECT_ID') == 'compile-only-invalid':
            raise RuntimeError('A real matching Firebase client configuration is required')
        password = os.environ.get('IOS_DISTRIBUTION_P12_PASSWORD')
        if password is None:
            raise RuntimeError('Missing secret: IOS_DISTRIBUTION_P12_PASSWORD')
        raw_profile = run(['security', 'cms', '-D', '-i', str(mobile)], capture=True)
        profile = plistlib.loads(raw_profile.encode())
        uuid = validate_profile(profile, team)
        signing = private / 'signing.keychain-db'
        key_password = secrets.token_urlsafe(32)
        previous = shlex.split(run(['security', 'list-keychains', '-d', 'user'], capture=True))
        profile_path = Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles' / (uuid + '.mobileprovision')
        installed_profile = False
        created_keychain = False
        try:
            run(['security', 'create-keychain', '-p', key_password, str(signing)], capture=True)
            created_keychain = True
            run(['security', 'set-keychain-settings', '-lut', '21600', str(signing)], capture=True)
            run(['security', 'unlock-keychain', '-p', key_password, str(signing)], capture=True)
            run(['security', 'import', str(p12), '-k', str(signing), '-P', password,
                 '-T', '/usr/bin/codesign', '-T', '/usr/bin/security'], capture=True)
            run(['security', 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s',
                 '-k', key_password, str(signing)], capture=True)
            run(['security', 'list-keychains', '-d', 'user', '-s', str(signing), *previous], capture=True)
            identities = run(['security', 'find-identity', '-v', '-p', 'codesigning', str(signing)], capture=True)
            expected = {hashlib.sha1(c).hexdigest().upper() for c in profile['DeveloperCertificates']}
            found = [h for h in re.findall(r'\b[0-9A-F]{40}\b', identities) if h in expected]
            if len(found) != 1:
                raise RuntimeError('Imported valid certificate does not uniquely match provisioning profile')
            profile_path.parent.mkdir(parents=True, exist_ok=True)
            if profile_path.exists():
                if profile_path.read_bytes() != mobile.read_bytes():
                    raise RuntimeError('Refusing to replace a different installed provisioning profile')
            else:
                shutil.copyfile(mobile, profile_path)
                installed_profile = True
            env = dict(os.environ, DT_FIREBASE_PLIST=str(firebase))
            run(['flutter', 'build', 'ios', '--release', '--config-only', '--no-codesign', '--build-number', args.build_number], env=env)
            archive = Path('build/ios/archive/Runner.xcarchive').resolve()
            if archive.exists():
                raise RuntimeError('Existing archive must be removed deliberately before a new release')
            # Only Runner/Release consumes these custom settings. Standard global
            # signing overrides would also provision Swift Package dependency targets.
            run(['xcodebuild', '-workspace', 'ios/Runner.xcworkspace', '-scheme', 'Runner',
                 '-configuration', 'Release', '-destination', 'generic/platform=iOS',
                 '-archivePath', str(archive), 'DT_RUNNER_TEAM=' + team,
                 'DT_RUNNER_SIGN_STYLE=Manual', 'DT_RUNNER_SIGN_IDENTITY=' + found[0],
                 'DT_RUNNER_PROFILE=' + uuid,
                 'DT_RUNNER_SIGN_FLAGS=--keychain ' + str(signing), 'archive'], env=env)
            app = archive / 'Products/Applications/Runner.app'
            run(['codesign', '--verify', '--deep', '--strict', str(app)], capture=True)
            signed_entitlements = plistlib.loads(run(
                ['codesign', '-d', '--entitlements', ':-', str(app)], capture=True).encode())
            if signed_entitlements.get('aps-environment') != 'production' or signed_entitlements.get('get-task-allow'):
                raise RuntimeError('Signed archive has incorrect production entitlements')
            export = Path('build/ios/ipa').resolve()
            if export.exists():
                raise RuntimeError('Existing export directory must be removed deliberately')
            options = private / 'ExportOptions.plist'
            options.write_bytes(plistlib.dumps(dict(method='app-store-connect', destination='export',
                teamID=team, signingStyle='manual', signingCertificate=found[0],
                provisioningProfiles={BUNDLE: uuid}, manageAppVersionAndBuildNumber=False,
                uploadSymbols=True)))
            run(['xcodebuild', '-exportArchive', '-archivePath', str(archive),
                 '-exportPath', str(export), '-exportOptionsPlist', str(options)], env=env)
            ipa_files = list(export.glob('*.ipa'))
            if len(ipa_files) != 1:
                raise RuntimeError('Expected exactly one exported IPA')
            if args.upload:
                key_id = os.environ.get('ASC_API_KEY_ID', '')
                issuer = os.environ.get('ASC_ISSUER_ID', '')
                if not re.fullmatch(r'[A-Z0-9]{10}', key_id) or not re.fullmatch(r'[0-9a-fA-F-]{36}', issuer):
                    raise RuntimeError('App Store Connect API key ID and issuer ID are required for upload')
                decode_secret('ASC_API_PRIVATE_KEY_BASE64', private / ('AuthKey_' + key_id + '.p8'))
                upload_env = dict(env, API_PRIVATE_KEYS_DIR=str(private))
                auth = ['--apiKey', key_id, '--apiIssuer', issuer]
                run(['xcrun', 'altool', '--validate-app', '-f', str(ipa_files[0]), '-t', 'ios', *auth], env=upload_env)
                run(['xcrun', 'altool', '--upload-app', '-f', str(ipa_files[0]), '-t', 'ios', *auth], env=upload_env)
            result = dict(source_sha=os.environ.get('GITHUB_SHA'), build=args.build_number,
                          distribution_signed=True, uploaded=args.upload,
                          review_submitted=False, device_push_geo_verified=False)
            Path('build/ios/release-result.json').write_text(json.dumps(result, indent=2) + '\n')
        finally:
            if installed_profile:
                profile_path.unlink(missing_ok=True)
            if created_keychain:
                subprocess.run(['security', 'list-keychains', '-d', 'user', '-s', *previous], capture_output=True)
                subprocess.run(['security', 'delete-keychain', str(signing)], capture_output=True)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, ValueError, OSError) as error:
        # No traceback/command arguments containing passwords or private input.
        print('Release stopped: ' + str(error), file=sys.stderr)
        sys.exit(1)
