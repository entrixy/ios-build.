import importlib.util
import plistlib
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('prepare_ios_config', ROOT/'scripts/prepare_ios_config.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class ConfigPreparationTest(unittest.TestCase):
    def test_missing_debug_removes_stale_config_and_release_requires_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {'TARGET_BUILD_DIR': tmp, 'UNLOCALIZED_RESOURCES_FOLDER_PATH': 'Runner.app', 'CONFIGURATION': 'Debug'}
            target = Path(tmp)/'Runner.app/GoogleService-Info.plist'
            target.parent.mkdir()
            target.write_bytes(b'stale-fixture')
            module.prepare(env)
            self.assertFalse(target.exists())
            with self.assertRaises(RuntimeError):
                module.prepare(dict(env, CONFIGURATION='Release', PLATFORM_NAME='iphoneos'))

    def test_injected_config_must_match_bundle_and_stay_outside_repo(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp)/'fixture.plist'
            config = dict(BUNDLE_ID='ru.tyotya.nanny.ios', GOOGLE_APP_ID='fixture', API_KEY='fixture',
                          GCM_SENDER_ID='fixture', PROJECT_ID='fixture')
            source.write_bytes(plistlib.dumps(config))
            env = dict(TARGET_BUILD_DIR=tmp, UNLOCALIZED_RESOURCES_FOLDER_PATH='Runner.app',
                       CONFIGURATION='Release', DT_FIREBASE_PLIST=str(source), PRODUCT_BUNDLE_IDENTIFIER=config['BUNDLE_ID'])
            module.prepare(env)
            self.assertEqual((Path(tmp)/'Runner.app/GoogleService-Info.plist').read_bytes(), source.read_bytes())
            with self.assertRaises(RuntimeError):
                module.prepare(dict(env, PRODUCT_BUNDLE_IDENTIFIER='different.bundle'))
            with self.assertRaises(RuntimeError):
                module.prepare(dict(env, DT_FIREBASE_PLIST=str(ROOT/'GoogleService-Info.plist')))


if __name__ == '__main__':
    unittest.main()
