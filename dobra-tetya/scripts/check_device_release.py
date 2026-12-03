#!/usr/bin/env python3
"""Compile an unsigned arm64 Release archive; never create/upload an IPA.

The synthetic Firebase plist exercises the release resource build phase. It is
not a working Firebase project or a replacement for the real private config.
Only diagnostics are uploaded by CI; the resulting archive is not a release.
"""
import json
import os
import plistlib
import subprocess
import tempfile
from pathlib import Path

from check_apple_toolchain import verify


def command(*args):
    return subprocess.check_output(args, text=True).strip()


if __name__ == '__main__':
    verify(command('xcodebuild', '-version'), command('xcrun', '--sdk', 'iphoneos', '--show-sdk-version'))
    with tempfile.TemporaryDirectory(prefix='tyotya-compile-only-') as temporary:
        config = Path(temporary) / 'GoogleService-Info.plist'
        config.write_bytes(plistlib.dumps(dict(
            BUNDLE_ID='ru.tyotya.nanny.ios', GOOGLE_APP_ID='1:000000000000:ios:0000000000000000000000',
            GCM_SENDER_ID='000000000000', PROJECT_ID='compile-only-invalid',
            API_KEY='compile-only-invalid', IS_ANALYTICS_ENABLED=False,
            IS_ADS_ENABLED=False, IS_GCM_ENABLED=True)))
        config.chmod(0o600)
        env = dict(os.environ, DT_FIREBASE_PLIST=str(config))
        subprocess.run(['flutter', 'build', 'ipa', '--release', '--no-codesign'], env=env, check=True)
    archive = Path('build/ios/archive/Runner.xcarchive')
    app = archive / 'Products/Applications/Runner.app'
    with (app / 'Info.plist').open('rb') as file:
        info = plistlib.load(file)
    assert info['CFBundleIdentifier'] == 'ru.tyotya.nanny.ios'
    assert info.get('DTSDKName', '').startswith('iphoneos26'), 'Unexpected device SDK'
    assert info.get('CFBundleDevelopmentRegion') == 'ru'
    assert info.get('CFBundleLocalizations') == ['ru']
    assert info.get('UIBackgroundModes') == ['location']
    assert (app / 'PrivacyInfo.xcprivacy').is_file(), 'Own privacy manifest is absent'
    assert (app / 'GoogleService-Info.plist').is_file(), 'Resource injection did not run'
    architectures = command('lipo', '-archs', str(app / info['CFBundleExecutable']))
    assert architectures == 'arm64', architectures
    symbols = command('nm', '-gj', str(app / info['CFBundleExecutable']))
    for helper in ['showNativeSettingsForTests', 'showNetworkFailureForTests', 'retryNetworkForTests']:
        assert helper not in symbols, 'DEBUG-only helper leaked into Release'
    assert not list(Path('build/ios/ipa').glob('*.ipa')), 'Compile-only job must not export an IPA'
    result = dict(source_sha=os.environ.get('GITHUB_SHA'), release_arm64_compiled=True,
                  sdk=info['DTSDKName'], version=info['CFBundleShortVersionString'],
                  build=info['CFBundleVersion'], firebase_config='synthetic compile-only fixture',
                  distribution_signed=False, uploadable=False, physical_device_tested=False)
    target = Path('.local-checks/release-check/result.json')
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(result, indent=2) + '\n')
    print('Unsigned arm64 Release archive compiled; NOT an uploadable or installable IPA')
