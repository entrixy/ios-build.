"""Personal packaging boundaries; no Apple account, device or simulator required."""
import copy
import plistlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import yaml
from prepare_personal_project import personal_spec
from package_personal_ipa import inspect_personal
from archive_device_release import verify_device_image
from test_simulator import review_test_products
from verify_release_isolation import verify_personal_integrations


class PersonalPackageTests(unittest.TestCase):
    def testInstallCandidatePreservesPackageIdentityAndExplicitlyDeniesCompleteAcceptance(self):
        import hashlib,json
        from mark_install_candidate import mark_candidate
        with tempfile.TemporaryDirectory() as directory:
            folder=Path(directory); data=b'synthetic packaging fixture'
            (folder/'fixture.ipa').write_bytes(data)
            original={'filename':'fixture.ipa','bytes':len(data),'sha256':hashlib.sha256(data).hexdigest(),
                      'source_sha':'a'*40,'physical_device_tested':False}
            (folder/'package.json').write_text(json.dumps(original))
            mark_candidate(folder)
            actual=json.loads((folder/'package.json').read_text())
            self.assertTrue(all(actual[key]==value for key,value in original.items()))
            self.assertEqual(actual['application_acceptance'],'pending')
            self.assertIs(actual['complete_application_checks_passed'],False)
            self.assertTrue(actual['known_unresolved_issues'])
            self.assertIn('ПОЛНАЯ ПРИЁМКА НЕ ЗАВЕРШЕНА',(folder/'TEST-STATUS.txt').read_text())

    def testInstallCandidateCannotLabelAChangedOrExternalPackage(self):
        import hashlib,json
        from mark_install_candidate import mark_candidate
        with tempfile.TemporaryDirectory() as directory:
            folder=Path(directory); original={'filename':'fixture.ipa','bytes':3,'sha256':hashlib.sha256(b'old').hexdigest()}
            (folder/'fixture.ipa').write_bytes(b'new')
            (folder/'package.json').write_text(json.dumps(original))
            with self.assertRaises(ValueError): mark_candidate(folder)
            self.assertEqual(json.loads((folder/'package.json').read_text()),original)
            self.assertFalse((folder/'TEST-STATUS.txt').exists())
            original['filename']='../outside.ipa'
            (folder/'package.json').write_text(json.dumps(original))
            with self.assertRaises(ValueError): mark_candidate(folder)

    def testInstallCandidateWorkflowLeavesCompleteAcceptanceAsAnIndependentRequirement(self):
        workflow=yaml.safe_load(Path('.github/workflows/install-candidate.yml').read_text())
        full=yaml.safe_load(Path('.github/workflows/functional-port.yml').read_text())
        self.assertEqual(workflow['on']['push']['branches'],['ci/install-candidate'])
        self.assertNotIn('ci/install-candidate',full['on']['push']['branches'])
        self.assertFalse(workflow['concurrency']['cancel-in-progress'])
        steps=workflow['jobs']['install_candidate']['steps']
        command='\n'.join(step.get('run','') for step in steps)
        self.assertIn('scripts/package_personal_ipa.py',command)
        self.assertIn('scripts/verify_release_isolation.py',command)
        self.assertIn('scripts/mark_install_candidate.py',command)
        package=next(step for step in steps if step.get('with',{}).get('path')=='.local-checks/ci/iphone11/')
        self.assertIn('acceptance-pending',package['with']['name'])
        self.assertEqual(package['if'],'success()')

    def testHostedXCTestIsAllowedOnlyInDebugAndCannotLeakIntoDistribution(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary)
            (app/'Info.plist').write_bytes(plistlib.dumps({'EntrixyBuildVariant':'personal'}))
            tests = app/'PlugIns/EntrixyAppTests.xctest'
            tests.mkdir(parents=True)
            verify_personal_integrations(app, debug=True)
            with self.assertRaises(RuntimeError): verify_personal_integrations(app)
            (app/'PlugIns/EntrixyWidget.appex').mkdir()
            with self.assertRaises(RuntimeError): verify_personal_integrations(app, debug=True)

    def testDebugXCTestExceptionCannotPermitAPNsOrAppGroups(self):
        for setting in [{'EntrixyAppGroup':'group.test'}, {'EntrixyPushEnvironment':'sandbox'},
                        {'UIBackgroundModes':['remote-notification']}]:
            with self.subTest(setting=setting), tempfile.TemporaryDirectory() as temporary:
                app = Path(temporary)
                (app/'Info.plist').write_bytes(plistlib.dumps(setting))
                (app/'PlugIns/EntrixyAppTests.xctest').mkdir(parents=True)
                with self.assertRaises(RuntimeError): verify_personal_integrations(app, debug=True)

    def testPersonalVariantUsesSameSourceAndDependenciesWithoutMutatingStoreCapabilities(self):
        source = yaml.safe_load(Path('project.yml').read_text())
        original = copy.deepcopy(source)
        personal = personal_spec(source)
        self.assertEqual(source, original)
        self.assertNotIn('EntrixyWidget', personal['targets'])
        app = personal['targets']['Entrixy']
        self.assertEqual(app['sources'], source['targets']['Entrixy']['sources'])
        self.assertEqual(personal['packages'], source['packages'])
        self.assertTrue(all(item.get('target') != 'EntrixyWidget' for item in app['dependencies']))
        self.assertEqual(plistlib.loads(Path('scripts/personal.entitlements').read_bytes()), {})
        self.assertEqual(app['settings']['base']['CODE_SIGN_ENTITLEMENTS[sdk=iphoneos*]'],'scripts/personal.entitlements')
        self.assertEqual(app['settings']['base']['CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]'],source['targets']['Entrixy']['settings']['base']['CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]'])
        properties = app['info']['properties']
        self.assertEqual(properties['UIBackgroundModes'], ['location', 'bluetooth-central'])
        self.assertNotIn('EntrixyAppGroup', properties)
        self.assertNotIn('EntrixyPushEnvironment', properties)
        self.assertEqual(personal['options']['deploymentTarget']['iOS'], '16.0')
        self.assertIn('EntrixyAppTests', personal['targets'])
        self.assertIn('EntrixyUITests', personal['targets'])

    def testPersonalPackageRejectsPaidIntegrationBeforeReadingLibrariesOrPackaging(self):
        for invalid in [{'EntrixyAppGroup':'group.test.app'}, {'EntrixyPushEnvironment':'production'},
                        {'UIBackgroundModes':['remote-notification']}, {'EntrixyBuildVariant':'store'}]:
            with self.subTest(invalid=invalid), tempfile.TemporaryDirectory() as temporary:
                app = Path(temporary)
                info = dict(EntrixyBuildVariant='personal', UIBackgroundModes=['location','bluetooth-central'])
                info.update(invalid)
                (app/'Info.plist').write_bytes(plistlib.dumps(info))
                with patch('package_personal_ipa.bundle_record', return_value={'minimum_ios':'16.0'}):
                    with self.assertRaises(ValueError): inspect_personal(app)

    def testArm64SimulatorCannotBeDistributedAsAnIPhonePackage(self):
        import struct
        def binary(platform):
            return struct.pack('<IiiIIIII',0xFEEDFACF,0x0100000C,0,2,1,24,0,0) + struct.pack('<IIIIII',0x32,24,platform,0,0,0)
        verify_device_image(binary(2))
        with self.assertRaises(ValueError): verify_device_image(binary(7))

    def testWholeSuiteKeepsCheckpointAssertionsButDoesNotEnableScreenshotCapture(self):
        with tempfile.TemporaryDirectory() as temporary:
            products = Path(temporary)
            source = products/'app.xctestrun'
            source.write_bytes(plistlib.dumps({'EntrixyUITests':{'TestBundlePath':'EntrixyUITests.xctest'}}))
            generated = review_test_products(products,capture=False)
            environment = plistlib.loads(generated.read_bytes())['EntrixyUITests']['EnvironmentVariables']
            self.assertEqual(environment['ENTRIXY_REVIEW_CAPTURE'],'0')
            self.assertEqual(environment['ENTRIXY_CHECKPOINT_ASSERTIONS'],'1')
            self.assertNotIn('EnvironmentVariables',plistlib.loads(source.read_bytes())['EntrixyUITests'])


if __name__ == '__main__': unittest.main()
