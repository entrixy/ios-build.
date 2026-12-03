#!/usr/bin/env python3
"""Isolated CI contract checks; no simulator, network, credentials or user data."""
import contextlib
import hashlib
import io
import json
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zlib
from export_ui_review import export_review
from test_simulator import review_test_products, requires_contact_receipt, read_contact_receipt, verify_contact_receipt, CONTACT_UI_TEST
from capture_simulator import create_booted_device
from prepare_review_simulator import prepared_device, runtime_metadata_before_scenarios


class ReviewPipelineTests(unittest.TestCase):
    def testFilesFailureDiagnosticsAreReadOnlyAndCannotHideCollectionErrors(self):
        from test_simulator import retain_files_failure_diagnostics
        with tempfile.TemporaryDirectory() as folder, contextlib.chdir(folder):
            with patch.dict('os.environ',{'GITHUB_ACTIONS':'false'}), patch('test_simulator.subprocess.run') as run:
                retain_files_failure_diagnostics('owned-device')
                run.assert_not_called()
            with patch.dict('os.environ',{'GITHUB_ACTIONS':'true'}), patch('test_simulator.subprocess.run',side_effect=subprocess.TimeoutExpired('log',35)) as run, patch('test_simulator.subprocess.check_output',side_effect=OSError('unavailable')):
                retain_files_failure_diagnostics('owned-device')
                command = run.call_args.args[0]
                self.assertEqual(command[:6],['xcrun','simctl','spawn','owned-device','log','show'])
                self.assertNotIn('terminate',command)
            report=json.loads(Path('.local-checks/ci/backup-files-diagnostics/diagnostics.json').read_text())
            self.assertEqual(report['errors'],['provider-log:TimeoutExpired','provider-sample:OSError'])
            self.assertEqual(report['samples'],[])
            with patch.dict('os.environ',{'GITHUB_ACTIONS':'true'}), patch('test_simulator.Path.mkdir',side_effect=OSError('disk full')), contextlib.redirect_stdout(io.StringIO()):
                retain_files_failure_diagnostics('owned-device')

    def testEveryCollectedFilesDiagnosticIsIncludedInTheEvidenceUpload(self):
        import yaml
        from test_simulator import retain_files_failure_diagnostics
        workflow=yaml.safe_load((Path(__file__).resolve().parents[1]/'.github/workflows/functional-port.yml').read_text())
        evidence=next(step for step in workflow['jobs']['compile']['steps'] if step.get('with',{}).get('name')=='iphone11-build-evidence')
        patterns=evidence['with']['path'].splitlines()
        def execute(command,**kwargs):
            if command[0]=='sample': Path(command[-1]).write_text('synthetic provider sample')
            elif 'stdout' in kwargs: kwargs['stdout'].write(b'synthetic provider log')
            return subprocess.CompletedProcess(command,0)
        with tempfile.TemporaryDirectory() as folder, contextlib.chdir(folder):
            with patch.dict('os.environ',{'GITHUB_ACTIONS':'true'}), patch('test_simulator.subprocess.run',side_effect=execute), patch('test_simulator.subprocess.check_output',return_value='100 - com.apple.fileproviderd\n'):
                retain_files_failure_diagnostics('owned-device')
            files=[file for file in Path('.local-checks/ci/backup-files-diagnostics').rglob('*') if file.is_file()]
            self.assertEqual(len(files),4)
            for file in files:
                self.assertTrue(any((pattern.endswith('/') and Path(pattern.rstrip('/')) in file.parents) or file.match(pattern) for pattern in patterns),str(file)+' is missing from CI evidence upload')

    def testWorkflowRunsTheWholeSuiteOnceBeforeReleaseAndNeverCancelsUsefulRuns(self):
        import yaml
        workflow=yaml.safe_load((Path(__file__).resolve().parents[1]/'.github/workflows/functional-port.yml').read_text())
        self.assertFalse(workflow['concurrency']['cancel-in-progress'])
        steps=workflow['jobs']['compile']['steps']
        prepare=next(step for step in steps if step.get('id')=='simulator_prepare')
        self.assertFalse(prepare.get('continue-on-error',False),'A failed simulator must stop build/test work on that runner')
        full=[i for i,s in enumerate(steps) if '--complete-suite' in s.get('run','')]
        self.assertEqual(len(full),1)
        command=steps[full[0]]['run']
        for partial in ['--test ','--only-native','--only-ui','-only-testing','--iterations']:
            self.assertNotIn(partial,command)
        release=next(i for i,s in enumerate(steps) if s.get('id')=='release_build')
        package=next(i for i,s in enumerate(steps) if s.get('id')=='personal_package')
        self.assertLess(full[0],release);self.assertLess(release,package)
        focus=next(i for i,s in enumerate(steps) if s.get('id')=='backup_files')
        self.assertLess(focus,full[0])
        self.assertIn('--test EntrixyUITests/NavigationUITests/testBackupFilesExportImportAndWrongPasswordPreserveExistingAccess',steps[focus]['run'])
        self.assertIn('--test EntrixyAppTests/BackupPresentationTests',steps[focus]['run'])
        self.assertIn('--test EntrixyAppTests/CoordinatedBackupFileWriterTests',steps[focus]['run'])
        self.assertIn('--iterations 2',steps[focus]['run'])
        self.assertNotIn('-retry-tests-on-failure',steps[focus]['run'])
        self.assertIn("steps.backup_files.outcome == 'success'",steps[full[0]]['if'])
        evidence=next(i for i,s in enumerate(steps) if s.get('name')=='Retain actual UI regression evidence')
        cleanup=next(i for i,s in enumerate(steps) if s.get('name')=='Release completed test simulator before Release compilation')
        self.assertLess(full[0],evidence);self.assertLess(evidence,cleanup);self.assertLess(cleanup,release)
        self.assertIn('--cleanup',steps[cleanup]['run'])
        self.assertIn("steps.application_tests.outcome == 'success'",steps[cleanup]['if'])
        self.assertIn("steps.application_tests.outcome == 'success'",steps[release]['if'])
        retention=next(s for s in steps if s.get('with',{}).get('name')=='Entrixy-iPhone11-personal-IPA')
        self.assertIn('success()',retention['if'])
        self.assertIn("steps.application_tests.outcome == 'success'",retention['if'])

    def testOldReceiptCannotReplaceAnObservedSuccessfulContactCase(self):
        from test_simulator import main
        value={'kind':'native-contact-server-flow','version':1,'run_id':'11111111-1111-4111-8111-111111111111',
               'object_uuid':'22222222-2222-4222-8222-222222222222','object_id':7,'registered':True,
               'created_verified':True,'edited_verified':True,'deleted_verified':True,'journal_entries':0}
        with tempfile.TemporaryDirectory() as root, contextlib.chdir(root):
            products=Path('.local-checks/DerivedData/Build/Products');products.mkdir(parents=True)
            (products/'original.xctestrun').write_text('fixture')
            app_receipt=Path('app-cache.json');app_receipt.write_text(json.dumps(value))
            retained=Path('.local-checks/ci/contact-server-complete.json');retained.parent.mkdir(parents=True)
            retained.write_text(json.dumps(value))
            def metadata(command,**kwargs):
                if '--show-sdk-version' in command: return '26.2'
                return json.dumps({'runtimes':[{'isAvailable':True,'identifier':'com.apple.CoreSimulator.SimRuntime.iOS-26-2','version':'26.2'}]})
            args=['test_simulator.py','--use-built-tests','--complete-suite','--prepared-device','prepared.json','--keep-prepared-device']
            with patch('sys.argv',args), patch('test_simulator.subprocess.check_output',side_effect=metadata), patch('test_simulator.subprocess.run'), patch('test_simulator.prepared_device',return_value='owned-device'), patch('test_simulator.review_test_products',return_value=products/'original-complete.xctestrun'), patch('test_simulator.contact_receipt_path',return_value=app_receipt), patch('test_simulator.run_xctest') as execute:
                with self.assertRaisesRegex(RuntimeError,'Missing completed contact UI case evidence'): main()
            self.assertFalse(retained.exists());execute.assert_called_once()

    def testFullSuiteRetainsServerReceiptBeforeLaterLocalResetClearsAppCache(self):
        from test_simulator import main
        value = {'kind':'native-contact-server-flow','version':1,'run_id':'11111111-1111-4111-8111-111111111111',
                 'object_uuid':'22222222-2222-4222-8222-222222222222','object_id':7,'registered':True,
                 'created_verified':True,'edited_verified':True,'deleted_verified':True,'journal_entries':0}
        with tempfile.TemporaryDirectory() as root, contextlib.chdir(root):
            products=Path('.local-checks/DerivedData/Build/Products');products.mkdir(parents=True)
            (products/'original.xctestrun').write_text('fixture')
            app_receipt=Path('app-cache.json')
            def metadata(command,**kwargs):
                if '--show-sdk-version' in command: return '26.2'
                return json.dumps({'runtimes':[{'isAvailable':True,'identifier':'com.apple.CoreSimulator.SimRuntime.iOS-26-2','version':'26.2'}]})
            def actual_cases(command,**kwargs):
                app_receipt.write_text(json.dumps(value))
                kwargs['on_case_finished']("Test Case '-[EntrixyUITests.NavigationUITests testContactPickerPopulatesSingleAndChosenMultipleNumberWithoutClosingTheObjectForm]' passed (1.0 seconds).")
                # The real later LocalReset scenario deliberately clears caches.
                app_receipt.unlink()
            args=['test_simulator.py','--use-built-tests','--complete-suite','--prepared-device','prepared.json','--keep-prepared-device']
            with patch('sys.argv',args), patch('test_simulator.subprocess.check_output',side_effect=metadata), patch('test_simulator.subprocess.run'), patch('test_simulator.prepared_device',return_value='owned-device'), patch('test_simulator.review_test_products',return_value=products/'original-complete.xctestrun'), patch('test_simulator.contact_receipt_path',return_value=app_receipt), patch('test_simulator.run_xctest',side_effect=actual_cases) as execute:
                main()
            self.assertFalse(app_receipt.exists())
            retained=Path('.local-checks/ci/contact-server-complete.json')
            self.assertEqual(read_contact_receipt(retained),value)
            execute.assert_called_once()

    def testSelectedBuiltNativeTestUsesExactProductsWithoutReopeningTheProject(self):
        from test_simulator import main
        target = 'EntrixyAppTests/OwnerRecoveryModelTests'
        with tempfile.TemporaryDirectory() as root, contextlib.chdir(root):
            products = Path('.local-checks/DerivedData/Build/Products')
            products.mkdir(parents=True); (products/'original.xctestrun').write_text('fixture')
            built = products/'original-complete.xctestrun'
            def metadata(command,**kwargs):
                if '--show-sdk-version' in command: return '26.2'
                return json.dumps({'runtimes':[{'isAvailable':True,'identifier':'com.apple.CoreSimulator.SimRuntime.iOS-26-2','version':'26.2'}]})
            args = ['test_simulator.py','--use-built-tests','--prepared-device','prepared.json','--keep-prepared-device','--test',target]
            with patch('sys.argv',args), patch('test_simulator.subprocess.check_output',side_effect=metadata), patch('test_simulator.prepared_device',return_value='owned-device'), patch('test_simulator.review_test_products',return_value=built) as prepare, patch('test_simulator.run_xctest') as execute, patch('test_simulator.retain_fixture_input_trace'), patch('test_simulator.cleanup_device') as cleanup:
                main()
                command = execute.call_args.args[0]
                self.assertIn('test-without-building',command)
                self.assertIn('-xctestrun',command)
                self.assertEqual(command[command.index('-xctestrun')+1],str(built))
                self.assertNotIn('-project',command); self.assertNotIn('-scheme',command)
                self.assertEqual(command[command.index('-resultBundlePath')+1],'.local-checks/TestResults/focused-tests.xcresult')
                self.assertIn('-only-testing:'+target,command)
                prepare.assert_called_once_with(products,capture=False)
                cleanup.assert_not_called()

    def testFailedXCTestRetainsContactReceiptButNeverConvertsFailureToSuccess(self):
        from test_simulator import main
        with tempfile.TemporaryDirectory() as root, contextlib.chdir(root):
            products = Path('.local-checks/DerivedData/Build/Products')
            products.mkdir(parents=True); (products/'original.xctestrun').write_text('fixture')
            def metadata(command,**kwargs):
                if '--show-sdk-version' in command: return '26.2'
                return json.dumps({'runtimes':[{'isAvailable':True,'identifier':'com.apple.CoreSimulator.SimRuntime.iOS-26-2','version':'26.2'}]})
            args = ['test_simulator.py','--use-built-tests','--prepared-device','prepared.json','--keep-prepared-device','--test',CONTACT_UI_TEST]
            failure = subprocess.CalledProcessError(65,['xcodebuild'])
            with patch('sys.argv',args), patch('test_simulator.subprocess.check_output',side_effect=metadata), patch('test_simulator.subprocess.run'), patch('test_simulator.prepared_device',return_value='owned-device'), patch('test_simulator.review_test_products',return_value=products/'original-complete.xctestrun'), patch('test_simulator.contact_receipt_path',return_value=Path('receipt.json')), patch('test_simulator.run_xctest',side_effect=failure), patch('test_simulator.retain_fixture_input_trace'), patch('test_simulator.retain_contact_receipt') as retain:
                with self.assertRaises(subprocess.CalledProcessError) as caught: main()
                self.assertIs(caught.exception,failure)
                retain.assert_called_once_with('owned-device',complete=False)

    def testActualContactReceiptIsRequiredForBothWholeSuiteAndExactUISelection(self):
        from types import SimpleNamespace
        for selected,native,expected in [([],False,True),([],True,False),([CONTACT_UI_TEST],False,True),([CONTACT_UI_TEST],True,True),(['EntrixyAppTests/BackupTests'],False,False)]:
            with self.subTest(selected=selected,native=native):
                self.assertEqual(requires_contact_receipt(SimpleNamespace(test=selected,only_native=native)),expected)

    def testContactReceiptRejectsLocalOnlyStateMissingAcksJournalActionsAndPrivateFields(self):
        value = {'kind':'native-contact-server-flow','version':1,'run_id':'11111111-1111-4111-8111-111111111111',
                 'object_uuid':'22222222-2222-4222-8222-222222222222','object_id':7,'registered':True,
                 'created_verified':True,'edited_verified':True,'deleted_verified':True,'journal_entries':0}
        with tempfile.TemporaryDirectory() as root:
            path = Path(root)/'receipt.json'
            path.write_text(json.dumps(value)); self.assertEqual(read_contact_receipt(path),value)
            verify_contact_receipt(read_contact_receipt(path))
            for key,rejected in [('registered',False),('created_verified',False),('edited_verified',False),('deleted_verified',False),('object_id',0),('journal_entries',1)]:
                with self.subTest(key=key):
                    invalid = dict(value); invalid[key] = rejected
                    path.write_text(json.dumps(invalid))
                    with self.assertRaises(RuntimeError): verify_contact_receipt(read_contact_receipt(path))
            for extra in [dict(value,device_secret='must-not-be-exported'),dict(value,object_id=True)]:
                path.write_text(json.dumps(extra))
                with self.assertRaises(RuntimeError): read_contact_receipt(path)
            path.unlink()
            with self.assertRaises(RuntimeError): read_contact_receipt(path)

    def testHostedInitialMetadataStallRecoversOnceBeforeAnyDeviceOrScenario(self):
        events = []
        def metadata(*args,**kwargs):
            events.append('metadata')
            if len(events) == 1:
                raise subprocess.TimeoutExpired(args[0],60)
            return '{"runtimes":[]}'
        def restart(*args,**kwargs):
            events.append('restart')
        with patch('prepare_review_simulator.subprocess.check_output',side_effect=metadata) as query,patch('prepare_review_simulator.run',side_effect=restart) as execute,patch.dict('os.environ',{'GITHUB_ACTIONS':'true'}):
            self.assertEqual(runtime_metadata_before_scenarios(),{'runtimes':[]})
            self.assertEqual(events,['metadata','restart','metadata'])
            self.assertEqual(query.call_count,2)
            self.assertEqual([c.kwargs for c in query.call_args_list],
                             [{'text':True,'timeout':60},{'text':True,'timeout':180}])
            execute.assert_called_once_with('killall','-9','com.apple.CoreSimulator.CoreSimulatorService',timeout=15,optional=True)

    def testMetadataStallNeverRestartsADevelopersSimulatorService(self):
        with patch('prepare_review_simulator.subprocess.check_output',side_effect=subprocess.TimeoutExpired('runtime-list',60)) as query,patch('prepare_review_simulator.run') as execute,patch.dict('os.environ',{'GITHUB_ACTIONS':'false'}):
            with self.assertRaises(subprocess.TimeoutExpired):
                runtime_metadata_before_scenarios()
            self.assertEqual(query.call_count,1)
            execute.assert_not_called()

    def testHostedMetadataRecoveryIsBoundedAndDoesNotHideOtherFailures(self):
        failures = [
            (subprocess.TimeoutExpired('runtime-list',60),2,1),
            (subprocess.CalledProcessError(1,'runtime-list'),1,0),
        ]
        for failure,queries,restarts in failures:
            with self.subTest(failure=type(failure).__name__),patch('prepare_review_simulator.subprocess.check_output',side_effect=failure) as query,patch('prepare_review_simulator.run') as execute,patch.dict('os.environ',{'GITHUB_ACTIONS':'true'}):
                with self.assertRaises(type(failure)):
                    runtime_metadata_before_scenarios()
                self.assertEqual(query.call_count,queries)
                self.assertEqual(execute.call_count,restarts)

    def preparedFixture(self, root):
        path = Path(root)/'device.json'
        report = {'source_sha':'a'*40,'runtime':'iOS-runtime','device':'11111111-1111-4111-8111-111111111111'}
        path.write_text(json.dumps(report))
        row = {'udid':report['device'],'name':'Entrixy preview tests','state':'Booted','deviceTypeIdentifier':'com.apple.CoreSimulator.SimDeviceType.iPhone-16'}
        return path,report,row

    def testPreparedDeviceRejectsDifferentSourceBeforeTouchingAnySimulator(self):
        with tempfile.TemporaryDirectory() as temporary:
            path,_,_ = self.preparedFixture(temporary)
            with patch('prepare_review_simulator.source_sha',return_value='b'*40),patch('prepare_review_simulator.subprocess.check_output') as execute:
                with self.assertRaisesRegex(RuntimeError,'source/runtime'):
                    prepared_device(path,'iOS-runtime')
                execute.assert_not_called()

    def testPreparedDeviceRejectsPersonalSimulatorEvenWithMatchingIdentifier(self):
        with tempfile.TemporaryDirectory() as temporary:
            path,_,row = self.preparedFixture(temporary); row['name'] = 'Personal iPhone'
            with patch('prepare_review_simulator.source_sha',return_value='a'*40),patch('prepare_review_simulator.subprocess.check_output',return_value=json.dumps({'devices':{'iOS-runtime':[row]}})),patch('prepare_review_simulator.run') as execute:
                with self.assertRaisesRegex(RuntimeError,'unowned'):
                    prepared_device(path,'iOS-runtime')
                execute.assert_not_called()

    def testPreparedDeviceIsReusedAfterUIHealthCheckWithoutBootingAnotherOne(self):
        with tempfile.TemporaryDirectory() as temporary:
            path,report,row = self.preparedFixture(temporary)
            with patch('prepare_review_simulator.source_sha',return_value='a'*40),patch('prepare_review_simulator.subprocess.check_output',return_value=json.dumps({'devices':{'iOS-runtime':[row]}})),patch('prepare_review_simulator.run') as execute:
                self.assertEqual(prepared_device(path,'iOS-runtime'),report['device'])
                execute.assert_called_once_with('xcrun','simctl','ui',report['device'],'appearance','light',timeout=60)

    def testUIServiceStallIsRecoveredBeforeAnyTestStarts(self):
        commands = []
        def execute(*args, **kwargs):
            commands.append(args)
            if args[1:3] == ('simctl', 'create'):
                return 'first' if sum(c[1:3] == ('simctl', 'create') for c in commands) == 1 else 'second'
            if args[1:4] == ('simctl', 'ui', 'first'):
                raise subprocess.TimeoutExpired(args, 60)
            return ''
        with patch('capture_simulator.run', side_effect=execute), patch.dict('os.environ', {'GITHUB_ACTIONS':'true'}):
            result = create_booted_device('tests', 'iphone', 'runtime', appearance='light')
        self.assertEqual(result, 'second')
        self.assertIn(('xcrun','simctl','delete','first'), commands)
        self.assertIn(('killall','-9','com.apple.CoreSimulator.CoreSimulatorService'), commands)
        self.assertEqual(commands[-1], ('xcrun','simctl','ui','second','appearance','light'))

    def testRepeatedPreparationFailureStopsInsteadOfStartingTests(self):
        def execute(*args, **kwargs):
            if args[1:3] == ('simctl','create'): return 'device'
            if args[1:3] == ('simctl','ui'): raise subprocess.TimeoutExpired(args,60)
            return ''
        with patch('capture_simulator.run',side_effect=execute),patch.dict('os.environ',{'GITHUB_ACTIONS':'false'}):
            with self.assertRaises(subprocess.TimeoutExpired):
                create_booted_device('tests','iphone','runtime',appearance='light')

    def testRendererStallAlsoRecoversBeforeAnyAppStarts(self):
        commands = []
        def execute(*args, **kwargs):
            commands.append(args)
            if args[1:3] == ('simctl','create'):
                return 'first' if sum(c[1:3] == ('simctl','create') for c in commands) == 1 else 'second'
            return ''
        def renderer(device):
            commands.append(('renderer',device))
            if device == 'first':
                raise subprocess.TimeoutExpired(('screenshot',device),90)
        with patch('capture_simulator.run',side_effect=execute),patch.dict('os.environ',{'GITHUB_ACTIONS':'true'}):
            result = create_booted_device('tests','iphone','runtime',appearance='light',readiness_probe=renderer)
        self.assertEqual(result,'second')
        self.assertLess(commands.index(('xcrun','simctl','delete','first')),commands.index(('renderer','second')))
        self.assertEqual(commands[-1],('renderer','second'))
        self.assertIn(('killall','-9','com.apple.CoreSimulator.CoreSimulatorService'),commands)

    def testRepeatedRendererFailureStopsAfterTwoDevices(self):
        commands = []
        def execute(*args, **kwargs):
            commands.append(args)
            return 'device' if args[1:3] == ('simctl','create') else ''
        def renderer(device):
            raise subprocess.TimeoutExpired(('screenshot',device),90)
        with patch('capture_simulator.run',side_effect=execute),patch.dict('os.environ',{'GITHUB_ACTIONS':'false'}):
            with self.assertRaises(subprocess.TimeoutExpired):
                create_booted_device('tests','iphone','runtime',appearance='light',readiness_probe=renderer)
        self.assertEqual(sum(c[1:3] == ('simctl','create') for c in commands),2)
        self.assertFalse(any(c[0] == 'killall' for c in commands))

    def testReviewConfigurationPreservesOriginalProductsAndAddsCaptureOnlyToUITarget(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            original = root / 'Entrixy.xctestrun'
            value = {'TestConfigurations':[{'TestTargets':[
                {'TestBundlePath':'__TESTROOT__/EntrixyAppTests.xctest','EnvironmentVariables':{'KEEP':'native'}},
                {'TestBundlePath':'__TESTROOT__/EntrixyUITests.xctest','EnvironmentVariables':{'KEEP':'ui'}}]}]}
            original.write_bytes(plistlib.dumps(value)); before = original.read_bytes()
            result = review_test_products(root)
            self.assertEqual(result.parent,original.parent); self.assertEqual(original.read_bytes(),before)
            targets = plistlib.loads(result.read_bytes())['TestConfigurations'][0]['TestTargets']
            self.assertNotIn('ENTRIXY_REVIEW_CAPTURE',targets[0]['EnvironmentVariables'])
            self.assertEqual(targets[1]['EnvironmentVariables'],{'KEEP':'ui','ENTRIXY_REVIEW_CAPTURE':'1'})
            complete = plistlib.loads(review_test_products(root,capture=False).read_bytes())
            complete_targets = complete['TestConfigurations'][0]['TestTargets']
            self.assertEqual(complete_targets[0],targets[0])
            self.assertEqual(complete_targets[1]['EnvironmentVariables'],{
                'KEEP':'ui','ENTRIXY_REVIEW_CAPTURE':'0','ENTRIXY_CHECKPOINT_ASSERTIONS':'1','ENTRIXY_LAYOUT_CAPTURE':'1'})
            self.assertEqual({k:v for k,v in complete_targets[1].items() if k != 'EnvironmentVariables'},
                             {k:v for k,v in targets[1].items() if k != 'EnvironmentVariables'})
            self.assertEqual(targets[1]['TestBundlePath'],'__TESTROOT__/EntrixyUITests.xctest')

    def exportFixture(self, *, duplicate=False, failed=False):
        source = Path(__file__).resolve().parents[1] / 'Tests/EntrixyUITests/NavigationUITests.swift'
        import re
        states = set(re.findall(r'reviewCapture\("([a-z0-9-]+)"',source.read_text()))
        def chunk(kind,data): return struct.pack('>I',len(data))+kind+data+struct.pack('>I',zlib.crc32(kind+data)&0xffffffff)
        raw = b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',1179,2556,8,0,0,0,0))
        raw += chunk(b'IDAT',zlib.compress((b'\0'+b'\xff'*1179)*2556))+chunk(b'IEND',b'')
        def export(command,**kwargs):
            root = Path(command[-1]); attachments=[]
            selected = sorted(states)[:1] if failed else sorted(states)
            for i,state in enumerate(selected):
                filename = str(i)+'.png';(root/filename).write_bytes(raw)
                attachments.append({'suggestedHumanReadableName':'review-'+state+'_0_fixture.png','exportedFileName':filename})
            if duplicate: attachments.append(attachments[0])
            (root/'manifest.json').write_text(json.dumps([{'testIdentifier':'NavigationUITests/fixture()','attachments':attachments}]))
        return states,raw,export

    def testOriginalScreenshotsAreCopiedWithoutRetouchingAndAllStatesAreRequired(self):
        states,raw,export = self.exportFixture()
        from prepare_ui_gallery import SCREENS
        self.assertEqual(states,set(SCREENS))
        with tempfile.TemporaryDirectory() as temporary,patch('export_ui_review.subprocess.run',side_effect=export),contextlib.redirect_stdout(io.StringIO()):
            report = export_review('fixture.xcresult',temporary,tests_succeeded=True,source_sha='a'*40)
            self.assertTrue(report['complete']);self.assertEqual(len(report['captures']),len(states))
            for frame in report['captures']:
                self.assertEqual((Path(temporary)/frame['file']).read_bytes(),raw)
                self.assertEqual(frame['sha256'],hashlib.sha256(raw).hexdigest())
            self.assertEqual(report['visual_review'],'pending');self.assertEqual(report['full_android_parity'],'pending')

    def testFailedRunRetainsPartialPicturesWithoutClaimingCompleteReview(self):
        _,_,export = self.exportFixture(failed=True)
        with tempfile.TemporaryDirectory() as temporary,patch('export_ui_review.subprocess.run',side_effect=export),contextlib.redirect_stdout(io.StringIO()):
            report = export_review('fixture.xcresult',temporary,tests_succeeded=False,source_sha='b'*40)
            self.assertFalse(report['complete']);self.assertFalse(report['tests_succeeded']);self.assertTrue(report['missing_states'])
            self.assertEqual(len(list(Path(temporary).glob('*.png'))),1)

    def testDuplicateStateFailsInsteadOfPublishingTenVersionsOfOneScreen(self):
        _,_,export = self.exportFixture(duplicate=True)
        with tempfile.TemporaryDirectory() as temporary,patch('export_ui_review.subprocess.run',side_effect=export):
            with self.assertRaisesRegex(RuntimeError,'Duplicate review state'):
                export_review('fixture.xcresult',temporary,tests_succeeded=True,source_sha='c'*40)


if __name__ == '__main__': unittest.main()
