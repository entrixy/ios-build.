#!/usr/bin/env python3
"""Inject local/CI Firebase client configuration, never from Git/webroot."""
import os
import plistlib
import shutil
from pathlib import Path


def prepare(env):
    source = env.get('DT_FIREBASE_PLIST')
    target = Path(env['TARGET_BUILD_DIR']) / env['UNLOCALIZED_RESOURCES_FOLDER_PATH'] / 'GoogleService-Info.plist'
    if not source:
        target.unlink(missing_ok=True)
        sideload_no_push = env.get('DT_SIDELOAD_NO_PUSH') == '1' and env.get('CODE_SIGNING_ALLOWED') == 'NO'
        if env.get('CONFIGURATION') != 'Debug' and env.get('PLATFORM_NAME') != 'iphonesimulator' and not sideload_no_push:
            raise RuntimeError('DT_FIREBASE_PLIST is required for a device release build')
        print('Firebase configuration absent: push disabled for this test build')
        return
    source = Path(source).resolve()
    repo = Path(__file__).resolve().parents[1]
    if source.is_relative_to(repo) or '/public_html/' in str(source):
        raise RuntimeError('Firebase config must be outside source repository and webroot')
    with source.open('rb') as f:
        config = plistlib.load(f)
    if config.get('BUNDLE_ID') != env['PRODUCT_BUNDLE_IDENTIFIER']:
        raise RuntimeError('Firebase Bundle ID does not match build')
    for key in ['GOOGLE_APP_ID', 'GCM_SENDER_ID', 'PROJECT_ID', 'API_KEY']:
        if not config.get(key):
            raise RuntimeError('Firebase client config is incomplete')
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)
    print('Firebase client configuration injected')


if __name__ == '__main__':
    prepare(os.environ)
