#!/usr/bin/env python3
"""Manual local App Store archive/export. Never uploads, creates IDs or imports keys."""
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

TEAM = 'CP46V8S2XP'
GROUP = 'group.com.entrixy.ios'
BUNDLES = {
    'Entrixy': ('com.entrixy.ios', 'Entrixy App Store 2026', '211c7025-0fee-4b84-b898-3687c85ffd91'),
    'EntrixyWidget': ('com.entrixy.ios.widget', 'Entrixy Widget App Store 2026', '12e6f110-c2c8-4aab-ac38-fc38247a4acf'),
}


def require(value, message):
    if not value:
        raise RuntimeError(message)


def capture(*args):
    return subprocess.check_output(args, stderr=subprocess.PIPE)


def decode_profile(path):
    return plistlib.loads(capture('security', 'cms', '-D', '-i', str(path)))


def check_entitlements(e, bundle, *, profile):
    require(e.get('application-identifier') == TEAM + '.' + bundle, 'Wrong application identifier')
    require(e.get('com.apple.developer.team-identifier') == TEAM, 'Wrong entitlement team')
    require(e.get('get-task-allow') is False, 'Distribution must disable get-task-allow')
    require(e.get('com.apple.security.application-groups') == [GROUP], 'Wrong App Group')
    if bundle == BUNDLES['Entrixy'][0]:
        require(e.get('aps-environment') == 'production', 'Production APNs required')
        require(e.get('com.apple.developer.networking.wifi-info') is True, 'Wi-Fi capability missing')
        domains = e.get('com.apple.developer.associated-domains', [])
        require(domains in (['*'], ['applinks:entrixy.com']) if profile else domains == ['applinks:entrixy.com'],
                'Unexpected Associated Domains entitlement')
    else:
        require(not e.get('aps-environment'), 'Unexpected widget APNs entitlement')


def check_profile(p, target, now=None):
    bundle, name, uuid = BUNDLES[target]
    require(p.get('Name') == name and p.get('UUID', '').lower() == uuid, 'Unexpected profile name/UUID')
    require(p.get('TeamIdentifier') == [TEAM] and p.get('ApplicationIdentifierPrefix') == [TEAM], 'Wrong profile team/prefix')
    require(p.get('Platform') == ['iOS'], 'Wrong provisioning platform')
    require(not p.get('ProvisionedDevices') and not p.get('ProvisionsAllDevices'), 'Not an App Store profile')
    require(p.get('ExpirationDate', dt.datetime.min) > (now or dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)), 'Expired profile')
    require(p.get('DeveloperCertificates'), 'Profile has no certificates')
    check_entitlements(p.get('Entitlements', {}), bundle, profile=True)


def verify_bundle(path, target, certificate, scratch):
    bundle = BUNDLES[target][0]
    info = plistlib.loads((path / 'Info.plist').read_bytes())
    require(info.get('CFBundleIdentifier') == bundle, 'Wrong built bundle ID')
    require(info.get('CFBundleShortVersionString') == '0.1.2' and str(info.get('CFBundleVersion')) == '7', 'Wrong version/build')
    require(info.get('DTPlatformName') == 'iphoneos', 'Not an iPhoneOS product')
    from archive_device_release import verify_device_image
    verify_device_image((path / info['CFBundleExecutable']).read_bytes())
    require((path / 'PrivacyInfo.xcprivacy').is_file(), 'Privacy manifest missing')
    profile = decode_profile(path / 'embedded.mobileprovision')
    check_profile(profile, target)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(path)], check=True)
    e = plistlib.loads(capture('codesign', '-d', '--entitlements', ':-', str(path)))
    check_entitlements(e, bundle, profile=False)
    prefix = scratch / target
    capture('codesign', '-d', '--extract-certificates', str(prefix), str(path))
    require(hashlib.sha1(Path(str(prefix) + '0').read_bytes()).hexdigest().upper() == certificate,
            'Product signed by an unexpected certificate')
    if target == 'Entrixy':
        from verify_release_isolation import MARKERS
        image = b''.join(p.read_bytes() for p in [path / info['CFBundleExecutable'], *path.glob('*.dylib')])
        require(not any(m in image for m in MARKERS), 'Release contains fixture code')
        require(info.get('EntrixyPushEnvironment') == 'production' and info.get('EntrixyAppGroup') == GROUP,
                'Wrong runtime push/group configuration')
        require('remote-notification' in info.get('UIBackgroundModes', []), 'Remote notification mode missing')
        require({p.name for p in (path / 'PlugIns').iterdir()} == {'EntrixyWidget.appex'}, 'Unexpected extensions/test bundles')
    return dict(bundle_id=bundle, version='0.1.2', build=7, profile_name=profile['Name'],
                profile_uuid=profile['UUID'], certificate_sha1=certificate, entitlements=e)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-sha', required=True, help='Exact checked-out commit, no branch names')
    parser.add_argument('--main-profile', required=True, type=Path)
    parser.add_argument('--widget-profile', required=True, type=Path)
    args = parser.parse_args()
    require(sys.platform == 'darwin', 'Run on the authorized Mac with Xcode and existing Distribution key')
    os.umask(0o077)
    require(Path('project.yml').is_file(), 'Run from the repository root')
    sha = capture('git', 'rev-parse', 'HEAD').decode().strip()
    require(re.fullmatch('[0-9a-f]{40}', args.source_sha) and sha == args.source_sha, 'Source SHA mismatch')
    require(not capture('git', 'status', '--porcelain', '--untracked-files=normal').strip(), 'Use a clean dedicated checkout')
    require(capture('xcodebuild', '-version').decode().startswith('Xcode 26.3\n'), 'Select reviewed Xcode 26.3')
    import yaml
    profiles = {'Entrixy': args.main_profile.resolve(), 'EntrixyWidget': args.widget_profile.resolve()}
    decoded = {target: decode_profile(path) for target, path in profiles.items()}
    for target, profile in decoded.items():
        check_profile(profile, target)
    common = set(decoded['Entrixy']['DeveloperCertificates']) & set(decoded['EntrixyWidget']['DeveloperCertificates'])
    require(len(common) == 1, 'Expected one common Distribution certificate')
    certificate = hashlib.sha1(next(iter(common))).hexdigest().upper()
    identities = capture('security', 'find-identity', '-v', '-p', 'codesigning').decode()
    require(any(certificate in line and ('Apple Distribution:' in line or 'iPhone Distribution:' in line) for line in identities.splitlines()),
            'Matching Distribution certificate/private key not available; no keys imported by this script')
    root = Path('.local-checks/store-archive')
    require(not root.exists(), 'Refusing to overwrite an existing archive/export')
    root.mkdir(parents=True, mode=0o700)
    spec = yaml.safe_load(Path('project.yml').read_text())
    spec['name'] = 'EntrixyStore'
    for target in BUNDLES:
        base = spec['targets'][target]['settings']['base']
        base.update(DEVELOPMENT_TEAM=TEAM, CODE_SIGN_STYLE='Manual', CODE_SIGN_IDENTITY=certificate,
                    PROVISIONING_PROFILE_SPECIFIER=BUNDLES[target][1])
    spec_path = Path('project.store.private.json')
    require(not spec_path.exists() and not Path('EntrixyStore.xcodeproj').exists(), 'Private generated project already exists')
    installed = []
    try:
        # Xcode 16+ profile directory. Never replace or delete an existing profile.
        dest = Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles'
        dest.mkdir(parents=True, exist_ok=True)
        for target, original in profiles.items():
            file = dest / (BUNDLES[target][2] + '.mobileprovision')
            if file.exists():
                require(file.read_bytes() == original.read_bytes(), 'Installed UUID has different profile bytes')
            else:
                with file.open('xb') as f:
                    f.write(original.read_bytes())
                installed.append(file)
        spec_path.write_text(json.dumps(spec, indent=2) + '\n')
        subprocess.run(['xcodegen', 'generate', '--spec', str(spec_path)], check=True)
        archive = root / 'Entrixy.xcarchive'
        subprocess.run(['xcodebuild', '-project', 'EntrixyStore.xcodeproj', '-scheme', 'Entrixy', '-configuration', 'Release',
                        '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS', '-derivedDataPath', str(root / 'DerivedData'),
                        '-archivePath', str(archive), 'ARCHS=arm64', 'ONLY_ACTIVE_ARCH=NO', 'archive'], check=True, timeout=3600)
        app = archive / 'Products/Applications/Entrixy.app'
        with tempfile.TemporaryDirectory() as temp:
            scratch = Path(temp)
            archive_report = {t: verify_bundle(app if t == 'Entrixy' else app / 'PlugIns/EntrixyWidget.appex', t, certificate, scratch) for t in BUNDLES}
        options = dict(method='app-store-connect', destination='export', signingStyle='manual', teamID=TEAM,
                       signingCertificate=certificate, provisioningProfiles={BUNDLES[t][0]: BUNDLES[t][1] for t in BUNDLES},
                       manageAppVersionAndBuildNumber=False, stripSwiftSymbols=True, uploadSymbols=False)
        options_path = root / 'ExportOptions.plist'
        options_path.write_bytes(plistlib.dumps(options))
        subprocess.run(['xcodebuild', '-exportArchive', '-archivePath', str(archive), '-exportPath', str(root / 'export'),
                        '-exportOptionsPlist', str(options_path)], check=True, timeout=1800)
        ipas = list((root / 'export').glob('*.ipa'))
        require(len(ipas) == 1, 'Expected exactly one exported IPA')
        with tempfile.TemporaryDirectory() as temp:
            with zipfile.ZipFile(ipas[0]) as z:
                require(not any(n.startswith('/') or '..' in Path(n).parts for n in z.namelist()), 'Unsafe IPA path')
            subprocess.run(['ditto', '-x', '-k', str(ipas[0]), temp], check=True)
            apps = list((Path(temp) / 'Payload').glob('*.app'))
            require(len(apps) == 1, 'Unexpected IPA payload')
            export_report = {t: verify_bundle(apps[0] if t == 'Entrixy' else apps[0] / 'PlugIns/EntrixyWidget.appex', t, certificate, Path(temp)) for t in BUNDLES}
        report = dict(source_sha=sha, team=TEAM, archive=archive_report, exported=export_report,
                      ipa_sha256=hashlib.sha256(ipas[0].read_bytes()).hexdigest(),
                      uploaded=False, app_review_submitted=False, physical_device_tested=False,
                      ui_verification='See separate CI result; archive/export is not UI acceptance')
        (root / 'verified-export.json').write_text(json.dumps(report, indent=2) + '\n')
        print('Local signed archive/export verified. No upload or App Review submission performed.')
    finally:
        spec_path.unlink(missing_ok=True)
        for path in installed:
            path.unlink(missing_ok=True)


if __name__ == '__main__':
    main()
