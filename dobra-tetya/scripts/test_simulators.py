#!/usr/bin/env python3
"""Fresh local simulators, explicit device types. Never reuses someone else's booted phone."""
import json
import plistlib
import time
import subprocess
import shutil
from pathlib import Path


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, **kwargs)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


if __name__ == '__main__':
    runtimes = json.loads(output('xcrun', 'simctl', 'list', 'runtimes', '-j'))['runtimes']
    candidates = [r for r in runtimes if r.get('isAvailable') and '.iOS-' in r['identifier']]
    if not candidates:
        raise SystemExit('No available iOS runtime; install one before running QA.')
    sdk = output('xcrun', '--sdk', 'iphonesimulator', '--show-sdk-version')
    matching = [r for r in candidates if r['version'] == sdk or r['version'].startswith(sdk + '.')]
    if not matching:
        raise SystemExit('No installed simulator runtime matching active SDK ' + sdk)
    runtime = matching[0]
    print('Simulator SDK/runtime:', sdk, runtime['identifier'], flush=True)
    Path('.local-checks/logs').mkdir(parents=True, exist_ok=True)
    # Ad-hoc simulator identity only. No Apple membership/profile or distribution key.
    entitlements = Path('.local-checks/simulator.entitlements').resolve()
    entitlements.parent.mkdir(parents=True, exist_ok=True)
    entitlements.write_bytes(plistlib.dumps({
        'application-identifier': 'TYOTYASIM1.ru.tyotya.nanny.ios',
        'keychain-access-groups': ['TYOTYASIM1.ru.tyotya.nanny.ios'],
        'get-task-allow': True,
    }))
    manifests = []
    types = json.loads(output('xcrun', 'simctl', 'list', 'devicetypes', '-j'))['devicetypes']
    ipad = next((t['identifier'] for t in types if '.iPad-Pro-13-inch-M4' in t['identifier']), None)
    if not ipad:
        raise SystemExit('Required 13-inch iPad simulator is absent')
    devices = [('iPhone-11', 'com.apple.CoreSimulator.SimDeviceType.iPhone-11'),
               ('iPhone-16', 'com.apple.CoreSimulator.SimDeviceType.iPhone-16'),
               ('iPhone-16-Pro-Max', 'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro-Max'),
               ('iPad-Pro-13', ipad)]
    # Compile test host once; cold Xcode/Firebase compilation exhausted the old
    # 600s test timeout before tests had time to run on the first phone.
    run('xcodebuild', '-workspace', 'ios/Runner.xcworkspace', '-scheme', 'Runner',
        '-configuration', 'Debug', '-destination', 'generic/platform=iOS Simulator',
        'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGN_IDENTITY=-', 'CODE_SIGN_STYLE=Manual',
        'DEVELOPMENT_TEAM=', 'PROVISIONING_PROFILE_SPECIFIER=', 'CODE_SIGNING_REQUIRED=NO',
        'CODE_SIGN_ENTITLEMENTS=' + str(entitlements), '-quiet', 'build-for-testing', timeout=1500)
    def create_ready_device(model, device_type):
        # Bounded recovery is only for cold environment preparation, before tests.
        for attempt in range(2):
            device = output('xcrun', 'simctl', 'create', 'Tyotya-QA-' + model, device_type, runtime['identifier'])
            try:
                print('Preparing simulator', model, 'attempt', attempt + 1, flush=True)
                run('xcrun', 'simctl', 'boot', device)
                run('xcrun', 'simctl', 'bootstatus', device, '-b', timeout=600)
                return device
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                subprocess.run(['xcrun','simctl','shutdown',device],check=False)
                subprocess.run(['xcrun','simctl','delete',device],check=False)
                if attempt == 1:
                    raise
                import os
                if os.environ.get('GITHUB_ACTIONS') == 'true':
                    # Exclusively owned disposable CI VM, never a developer's Mac.
                    subprocess.run(['killall','-9','com.apple.CoreSimulator.CoreSimulatorService'],check=False)

    for model, device_type in devices:
        udid = create_ready_device(model, device_type)
        try:
            run('xcrun', 'simctl', 'status_bar', udid, 'override', '--time', '9:41', '--dataNetwork', 'wifi', '--wifiMode', 'active', '--wifiBars', '3', '--batteryState', 'charged', '--batteryLevel', '100')
            run('xcodebuild', '-workspace', 'ios/Runner.xcworkspace', '-scheme', 'Runner',
                '-configuration', 'Debug', '-destination', 'platform=iOS Simulator,id=' + udid,
                '-resultBundlePath', '.local-checks/logs/' + model + '.xcresult',
                'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGN_IDENTITY=-', 'CODE_SIGN_STYLE=Manual',
                'DEVELOPMENT_TEAM=', 'PROVISIONING_PROFILE_SPECIFIER=', 'CODE_SIGNING_REQUIRED=NO',
                'CODE_SIGN_ENTITLEMENTS=' + str(entitlements), '-parallel-testing-enabled', 'NO', 'test-without-building', timeout=900)
            container = Path(output('xcrun', 'simctl', 'get_app_container', udid, 'ru.tyotya.nanny.ios', 'data'))
            frames = container / 'Documents' / 'qa-screenshots'
            for name in ['00-launch-storyboard', '01-guest', '02-native-settings', '03-network-error']:
                frame = frames / (name + '.png')
                if not frame.is_file():
                    raise SystemExit('Expected native stage screenshot is absent: ' + name)
                shutil.copyfile(frame, '.local-checks/logs/' + model + '-' + name + '.png')
            run('xcrun', 'simctl', 'launch', udid, 'ru.tyotya.nanny.ios')
            run('xcrun', 'simctl', 'io', udid, 'screenshot',
                '.local-checks/logs/' + model + '-launch.png')
            # Public guest page only: fresh simulator, no live account credentials.
            time.sleep(25)
            run('xcrun', 'simctl', 'io', udid, 'screenshot',
                '.local-checks/logs/' + model + '-guest-after-load.png')
            manifests.append({'model': model, 'runtime': runtime['identifier'], 'udid': udid, 'native_tests': 'passed', 'signing': 'ad-hoc simulator only'})
        finally:
            # Cleanup even when xcodebuild failed; do not mask the build's result.
            subprocess.run(['xcrun', 'simctl', 'shutdown', udid], check=False)
            subprocess.run(['xcrun', 'simctl', 'delete', udid], check=False)
            Path('.local-checks/logs/devices.json').write_text(json.dumps(manifests, indent=2)+'\n')
