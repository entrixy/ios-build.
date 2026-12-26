#!/usr/bin/env python3
"""Run hosted native unit tests on a disposable simulator, isolated from live preview."""
import argparse
import hashlib
import json
import plistlib
import os
from pathlib import Path
import subprocess
import struct
import shutil
from capture_simulator import create_booted_device, cleanup_device
from export_ui_review import export_review
from prepare_review_simulator import prepared_device, runtime_metadata_before_scenarios
from run_xctest import run_xctest


def retain_timeout_diagnostics(device):
    """Read-only evidence even when XCTest cannot finalize its xcresult."""
    output = Path('.local-checks/ci/timeout-diagnostics')
    output.mkdir(parents=True, exist_ok=True)
    record = dict(kind='owned-simulator-timeout', device=device, samples=[], errors=[])
    try:
        pids = subprocess.check_output(['pgrep', '-f', r'/Entrixy\.app/Entrixy$'],text=True,timeout=5).split()
        for pid in pids[:2]:
            if not pid.isdecimal(): continue
            executable = subprocess.check_output(['ps','-p',pid,'-o','comm='],text=True,timeout=5).strip()
            if '/CoreSimulator/Devices/'+device+'/' not in executable: continue
            destination = output/('app-'+pid+'.sample.txt')
            subprocess.run(['sample',pid,'3','1','-file',str(destination)],check=True,capture_output=True,timeout=12)
            record['samples'].append(destination.name)
    except (OSError,subprocess.SubprocessError) as error:
        record['errors'].append('sample:'+type(error).__name__)
    try:
        services = subprocess.check_output(['pgrep','-u',str(os.getuid()),'-f','/CoreSimulatorService$'],text=True,timeout=5).split()
        for pid in services[:1]:
            if not pid.isdecimal(): continue
            destination = output/('simulator-'+pid+'.sample.txt')
            subprocess.run(['sample',pid,'3','1','-file',str(destination)],check=True,capture_output=True,timeout=12)
            record['samples'].append(destination.name)
    except (OSError,subprocess.SubprocessError) as error:
        record['errors'].append('simulator-sample:'+type(error).__name__)
    try:
        subprocess.run(['xcrun','simctl','io',device,'screenshot','--type=png',str(output/'screen.png')],
                       check=True,capture_output=True,timeout=12)
    except (OSError,subprocess.SubprocessError) as error:
        record['errors'].append('screen:'+type(error).__name__)
    (output/'diagnostics.json').write_text(json.dumps(record,indent=2)+'\n')


def _collect_files_failure_diagnostics(device):
    """Read-only File Provider evidence on a disposable Actions simulator only.

    Failure diagnostics never retry a scenario, restart a service, touch the
    provider's files or change the original XCTest result.
    """
    if os.environ.get('GITHUB_ACTIONS') != 'true':
        return
    output = Path('.local-checks/ci/backup-files-diagnostics')
    output.mkdir(parents=True,exist_ok=True)
    record = dict(kind='owned-simulator-files-failure',device=device,samples=[],errors=[])
    predicate = 'process == "fileproviderd" OR process == "filecoordinationd" OR subsystem BEGINSWITH "com.apple.FileProvider" OR subsystem BEGINSWITH "com.apple.FileCoordination"'
    try:
        with (output/'provider.log').open('wb') as handle:
            result = subprocess.run(['xcrun','simctl','spawn',device,'log','show','--last','15m','--style','compact','--info','--debug','--predicate',predicate],
                                    stdout=handle,stderr=subprocess.STDOUT,timeout=35)
            record['log_exit_code'] = result.returncode
    except (OSError,subprocess.SubprocessError) as error:
        record['errors'].append('provider-log:'+type(error).__name__)
    try:
        services = subprocess.check_output(['xcrun','simctl','spawn',device,'launchctl','list'],text=True,timeout=15)
        rows = [row for row in services.splitlines() if 'fileprovider' in row.lower() or 'filecoordination' in row.lower()]
        (output/'provider-services.txt').write_text('\n'.join(rows)+'\n')
        for row in rows[:4]:
            fields = row.split()
            if not fields or not fields[0].isdecimal(): continue
            pid = fields[0]
            destination = output/('provider-'+pid+'.sample.txt')
            subprocess.run(['sample',pid,'3','1','-file',str(destination)],check=True,capture_output=True,timeout=12)
            record['samples'].append(destination.name)
    except (OSError,subprocess.SubprocessError) as error:
        record['errors'].append('provider-sample:'+type(error).__name__)
    (output/'diagnostics.json').write_text(json.dumps(record,indent=2)+'\n')
    print('Retained Files failure diagnostics:',json.dumps(record,sort_keys=True),flush=True)


def retain_files_failure_diagnostics(device):
    try:
        _collect_files_failure_diagnostics(device)
    except (OSError,subprocess.SubprocessError) as error:
        print('Could not retain Files failure diagnostics:',type(error).__name__,flush=True)


def device_screen_probe(device):
    """Read the full native renderer without reopening or replaying a scenario.

    XCUIScreen's current iPhone16 PNGs are1178 pixels wide. Keep that evidence
    untouched and measure simctl separately before choosing Store assets.
    This post-test diagnostic may show another foreground surface; it is never
    automatically treated as a gallery or App Store product screenshot.
    """
    root = Path('.local-checks/ci'); root.mkdir(parents=True, exist_ok=True)
    target = root / 'native-device-probe.png'
    subprocess.run(['xcrun','simctl','io',device,'screenshot','--type=png',str(target)],check=True,timeout=30)
    data = target.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n' or len(data) < 29:
        raise RuntimeError('Invalid native renderer probe')
    width,height = struct.unpack('>II',data[16:24])
    report = {'kind':'native-renderer-diagnostic','width':width,'height':height,
        'has_alpha_channel':data[25] in [4,6], 'sha256':hashlib.sha256(data).hexdigest(),
        'matches_iphone16_store_size':(width,height)==(1179,2556),
        'product_content_review':'pending','is_submission_asset':False,
        'replayed_or_relaunched':False}
    (root / 'native-device-probe.json').write_text(json.dumps(report,indent=2)+'\n')
    print('Full native renderer probe:',width,height,'; product/content acceptance remains pending',flush=True)


def review_test_products(products, *, capture=True):
    candidates = [path for path in products.glob('*.xctestrun') if not path.name.endswith(('-review.xctestrun','-complete.xctestrun'))]
    if len(candidates) != 1:
        raise RuntimeError('Expected one exact build-for-testing configuration')
    source = candidates[0]
    data = plistlib.loads(source.read_bytes())
    configurations = data.get('TestConfigurations')
    targets = ([target for configuration in configurations for target in configuration.get('TestTargets', [])]
               if configurations else [value for value in data.values() if isinstance(value, dict) and 'TestBundlePath' in value])
    ui_targets = [target for target in targets if 'EntrixyUITests' in str(target.get('TestBundlePath', ''))]
    if len(ui_targets) != 1:
        raise RuntimeError('Expected the compiled EntrixyUITests target')
    environment = ui_targets[0].setdefault('EnvironmentVariables', {})
    environment['ENTRIXY_REVIEW_CAPTURE'] = '1' if capture else '0'
    if not capture:
        environment['ENTRIXY_CHECKPOINT_ASSERTIONS'] = '1'
        environment['ENTRIXY_LAYOUT_CAPTURE'] = '1'
    # Keep __TESTROOT__ relative paths valid: the copy stays beside the original.
    destination = source.with_name(source.stem + ('-review' if capture else '-complete') + '.xctestrun')
    destination.write_bytes(plistlib.dumps(data))
    return destination


def retain_fixture_input_trace(device, *, review):
    """Read only the fixed non-personal trace from this owned simulator fixture."""
    try:
        container = Path(subprocess.check_output(['xcrun','simctl','get_app_container',device,'com.entrixy.ios','data'],text=True,timeout=15).strip())
        trace = container/'Library/Caches/stage-two-input.jsonl'
        if trace.is_file() and trace.stat().st_size <= 1_048_576:
            destination = Path('.local-checks/ci')/('review-native-input.jsonl' if review else 'focused-native-input.jsonl')
            destination.parent.mkdir(parents=True,exist_ok=True)
            shutil.copyfile(trace,destination)
            print('Retained isolated native input trace:',destination,flush=True)
    except (OSError,subprocess.SubprocessError) as error:
        print('Could not retain isolated native input trace:',type(error).__name__,flush=True)



CONTACT_UI_TEST = 'EntrixyUITests/NavigationUITests/testContactPickerPopulatesSingleAndChosenMultipleNumberWithoutClosingTheObjectForm'
CONTACT_RECEIPT = 'live-contact-server-receipt.json'


def requires_contact_receipt(args):
    # Explicit test selectors override the broad native/UI choice in xcodebuild.
    return CONTACT_UI_TEST in args.test if args.test else not args.only_native


def contact_receipt_path(device):
    container = Path(subprocess.check_output(['xcrun','simctl','get_app_container',device,'com.entrixy.ios','data'],text=True,timeout=30).strip())
    if not container.is_absolute() or not container.is_dir():
        raise RuntimeError('Missing owned contact-test application container')
    return container/'Library/Caches'/CONTACT_RECEIPT


def read_contact_receipt(path):
    if not path.is_file() or path.stat().st_size > 16_384:
        raise RuntimeError('Missing bounded actual contact/server receipt')
    value = json.loads(path.read_text())
    flags = ['registered','created_verified','edited_verified','deleted_verified']
    expected = {'kind','version','run_id','object_uuid','object_id','journal_entries',*flags}
    if (type(value) is not dict or set(value) != expected
            or value['kind'] != 'native-contact-server-flow'
            or type(value['version']) is not int or value['version'] != 1
            or any(type(value[key]) is not bool for key in flags)
            or any(type(value[key]) is not int for key in ['object_id','journal_entries'])
            or any(type(value[key]) is not str or len(value[key]) > 36 for key in ['run_id','object_uuid'])):
        raise RuntimeError('Unexpected contact receipt schema; refusing to export private fields')
    return value


def verify_contact_receipt(value):
    import uuid
    uuid.UUID(value['run_id']); uuid.UUID(value['object_uuid'])
    if (value['object_id'] <= 0 or value['journal_entries'] != 0
            or not all(value[key] for key in ['registered','created_verified','edited_verified','deleted_verified'])):
        raise RuntimeError('Actual native UI registration/create/edit/delete was not fully confirmed by server snapshots')


def retained_contact_receipt_path(*, complete):
    return Path('.local-checks/ci')/('contact-server-complete.json' if complete else 'contact-server-focused.json')


def retain_contact_receipt(device, *, complete):
    value = read_contact_receipt(contact_receipt_path(device))
    destination = retained_contact_receipt_path(complete=complete)
    destination.parent.mkdir(parents=True,exist_ok=True)
    # A strict allowlist makes even an incomplete diagnostic safe to retain.
    destination.write_text(json.dumps(value,indent=2)+'\n')
    verify_contact_receipt(value)
    print('Actual native contact selection -> registration -> create/edit/delete verified:',destination,flush=True)
    return value


def main():
    parser = argparse.ArgumentParser()
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--only-native", action="store_true", help="Run hosted native tests without UI automation")
    selection.add_argument("--only-ui", action="store_true", help="Run unchanged UI assertions on a fresh runner without hosted unit tests")
    parser.add_argument("--use-built-tests", action="store_true", help="Run the existing build-for-testing products without rebuilding")
    parser.add_argument('--review-captures', action='store_true', help='Capture named UI checkpoints during the same native/UI test pass')
    parser.add_argument('--complete-suite', action='store_true', help='Run all hosted/UI assertions without screenshot collection')
    parser.add_argument('--checkpoint-assertions',action='store_true',help='Use the complete suite checkpoint assertions during an explicitly selected UI follow-up, without screenshots')
    parser.add_argument('--prepared-device',type=Path,help='Use the verified source/runtime-matched device prepared before compilation')
    parser.add_argument('--test',action='append',default=[],help='Exact EntrixyUITests method for focused diagnosis; never exports a gallery')
    parser.add_argument('--iterations',type=int,default=1,help='Repeat every selected diagnostic test; not a retry-on-failure')
    parser.add_argument('--keep-prepared-device',action='store_true',help='Leave the owned prepared device for the next pass; workflow finally must clean up')
    parser.add_argument("--startup-timeout", type=int, default=300, help="Bound first XCTest suite launch separately from case execution (30–900 seconds)")
    args = parser.parse_args()
    if not 30 <= args.startup_timeout <= 900:
        parser.error("--startup-timeout must be between 30 and 900 seconds")
    if args.checkpoint_assertions and (not args.test or not args.use_built_tests or args.review_captures or args.complete_suite):
        parser.error('--checkpoint-assertions requires selected built tests without captures or complete-suite')
    if args.complete_suite and (args.review_captures or args.only_native or args.only_ui or args.test):
        parser.error('--complete-suite cannot be combined with partial selections or screenshot collection')
    if args.test and (args.review_captures or args.complete_suite or any(not name.startswith(('EntrixyUITests/NavigationUITests/test','EntrixyAppTests/')) or not name.replace('/','').replace('_','').isalnum() for name in args.test)):
        parser.error('--test requires exact native/UI targets without complete-suite or captures')
    if not 1 <= args.iterations <= 3 or (args.iterations != 1 and not args.test):
        parser.error('--iterations 2 or 3 requires explicit diagnostic --test selection')
    if args.keep_prepared_device and (not args.prepared_device or not (args.test or args.review_captures or args.complete_suite)):
        parser.error('--keep-prepared-device requires a prepared device and an explicit diagnostic or complete review pass')
    if args.review_captures and (not args.use_built_tests or args.only_native):
        parser.error('--review-captures requires --use-built-tests and UI tests')
    if args.use_built_tests:
        products = Path('.local-checks/DerivedData/Build/Products')
        if not list(products.glob('*.xctestrun')):
            parser.error('--use-built-tests requires build-for-testing products in .local-checks/DerivedData')
    sdk = subprocess.check_output(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-version'], text=True, timeout=60).strip()
    runtimes = runtime_metadata_before_scenarios()['runtimes']
    runtime = next(r['identifier'] for r in runtimes if r.get('isAvailable') and '.iOS-' in r['identifier'] and (r['version'] == sdk or r['version'].startswith(sdk + '.')))
    device = prepared_device(args.prepared_device,runtime) if args.prepared_device else create_booted_device('isolated unit tests', 'com.apple.CoreSimulator.SimDeviceType.iPhone-16', runtime, appearance='light')
    result = Path('.local-checks/TestResults')/('focused-tests.xcresult' if args.test and not args.checkpoint_assertions else 'combined-review.xcresult')
    explicit_result = args.use_built_tests or args.review_captures or args.complete_suite or args.checkpoint_assertions
    tests_succeeded = False
    contact_required = requires_contact_receipt(args)
    collected_receipts = []
    expected_contact_cases = args.iterations if args.test else 1
    contact_pass = "Test Case '-[EntrixyUITests.NavigationUITests " + CONTACT_UI_TEST.rsplit('/',1)[1] + "]' passed ("
    def retain_completed_contact(line):
        files_case = "Test Case '-[EntrixyUITests.NavigationUITests testBackupFilesExportImportAndWrongPasswordPreserveExistingAccess]' "
        if line.startswith(files_case) and ('passed (' in line or 'failed (' in line):
            retain_fixture_input_trace(device,review=args.review_captures or args.complete_suite)
            if 'failed (' in line:
                retain_files_failure_diagnostics(device)
        if not contact_required or not line.startswith(contact_pass): return
        if len(collected_receipts) >= expected_contact_cases:
            raise RuntimeError('Unexpected replay of the contact UI case')
        value = retain_contact_receipt(device,complete=args.complete_suite)
        collected_receipts.append(value)
        if expected_contact_cases > 1:
            path = retained_contact_receipt_path(complete=args.complete_suite)
            path.with_name(path.stem+'-iteration-'+str(len(collected_receipts))+path.suffix).write_text(json.dumps(value,indent=2)+'\n')
    try:
        if contact_required:
            # Only the disposable job-owned simulator receives these fixtures.
            # Production contact selection requires no address-book permission.
            subprocess.run(['xcrun','simctl','install',device,'.local-checks/DerivedData/Build/Products/Debug-iphonesimulator/Entrixy.app'],check=True,timeout=60)
            subprocess.run(['xcrun','simctl','privacy',device,'grant','contacts','com.entrixy.ios'],check=True,timeout=30)
            # Never accept a retained receipt from the earlier focus/full pass.
            contact_receipt_path(device).unlink(missing_ok=True)
            retained_contact_receipt_path(complete=args.complete_suite).unlink(missing_ok=True)
        command = ['xcodebuild', '-destination', 'id=' + device,
            '-parallel-testing-enabled', 'NO', 'test-without-building' if args.use_built_tests else 'test']
        # An exact built xctestrun avoids reopening the project/package graph
        # inside the bounded XCTest startup window. Never rebuild or replay.
        if explicit_result:
            result.parent.mkdir(parents=True,exist_ok=True)
            if result.exists():
                raise RuntimeError('Review result already exists; do not mix test runs')
            command += ['-xctestrun',str(review_test_products(Path('.local-checks/DerivedData/Build/Products'),capture=args.review_captures)),'-resultBundlePath',str(result)]
        else:
            command += ['-project',os.environ.get('ENTRIXY_TEST_PROJECT','Entrixy.xcodeproj'),'-scheme','EntrixyTests','-configuration','Debug',
                        '-derivedDataPath','.local-checks/DerivedData','CODE_SIGNING_ALLOWED=YES','CODE_SIGN_IDENTITY=-']
        if args.test:
            command.extend('-only-testing:'+name for name in args.test)
            if args.iterations > 1:
                command.extend(['-test-iterations',str(args.iterations)])
        elif args.only_ui:
            command.append('-only-testing:EntrixyUITests')
        elif args.only_native:
            command.append('-only-testing:EntrixyAppTests')
        # The complete suite also includes native map gestures and bounded
        # counters. Keep a finite 90-minute budget on slower hosted Macs;
        # launch detection, assertions and the no-replay policy are unchanged.
        run_xctest(command,startup_timeout=args.startup_timeout,timeout=5400 if args.review_captures or args.complete_suite else 1800,
                   report_path=Path('.local-checks/ci/xctest-progress.json'),
                   timeout_diagnostics=lambda: retain_timeout_diagnostics(device),
                   on_case_finished=retain_completed_contact)
        if contact_required:
            if len(collected_receipts) != expected_contact_cases:
                raise RuntimeError('Missing completed contact UI case evidence')
            retained = read_contact_receipt(retained_contact_receipt_path(complete=args.complete_suite))
            verify_contact_receipt(retained)
            if retained != collected_receipts[-1]:
                raise RuntimeError('Retained contact evidence changed after verification')
        tests_succeeded = True
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired, RuntimeError, ValueError):
        if contact_required:
            try:
                if collected_receipts:
                    verify_contact_receipt(read_contact_receipt(retained_contact_receipt_path(complete=args.complete_suite)))
                else:
                    retain_contact_receipt(device,complete=args.complete_suite)
            except (OSError,subprocess.SubprocessError,RuntimeError,ValueError) as diagnostic_error:
                # Preserve the original XCTest failure, including when the UI
                # passed but a hosted case failed. The report allowlist still
                # rejects secrets and incomplete reports cannot pass the gate.
                print('Contact/server receipt diagnostic:',type(diagnostic_error).__name__,flush=True)
        # Retain the exact failed UI frame/hierarchy instead of guessing from a
        # different capture process. Diagnostics must not hide the test failure.
        results = [result] if explicit_result and result.exists() else list(Path('.local-checks/DerivedData/Logs/Test').glob('*.xcresult'))
        if results:
            result = max(results, key=lambda p: p.stat().st_mtime)
            destination = Path('.local-checks/ci/ui-failure-attachments')
            destination.mkdir(parents=True, exist_ok=True)
            try:
                subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments',
                    # Test teardown PNGs are keepAlways attachments, not Xcode
                    # issue attachments. --only-failures silently omitted them.
                    '--path', str(result), '--output-path', str(destination)], timeout=90)
            except (OSError, subprocess.TimeoutExpired) as diagnostic_error:
                print('Could not export failure attachments:', diagnostic_error, flush=True)
        raise
    finally:
        try:
            if args.test or args.review_captures:
                retain_fixture_input_trace(device,review=args.review_captures)
            if args.review_captures:
                try: device_screen_probe(device)
                except (OSError,RuntimeError,subprocess.SubprocessError) as error:
                    print('Could not read native renderer probe:',error,flush=True)
            if args.review_captures and result.exists():
                if tests_succeeded:
                    export_review(result,Path('.local-checks/ci/screenshots'),tests_succeeded=True)
                else:
                    try: export_review(result,Path('.local-checks/ci/screenshots'),tests_succeeded=False)
                    except Exception as error: print('Could not export partial UI review:',error,flush=True)
        finally:
            if not args.keep_prepared_device:
                cleanup_device(device)


if __name__ == '__main__':
    main()
