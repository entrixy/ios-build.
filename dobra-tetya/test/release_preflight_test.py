import datetime
import importlib.util
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from check_apple_toolchain import verify
from build_signed_ipa import validate_profile


class ReleasePreflightTest(unittest.TestCase):
    def profile(self):
        return dict(ExpirationDate=datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(days=10),
                    TeamIdentifier=['ABCDEF1234'], ApplicationIdentifierPrefix=['OLDPREFIX1'],
                    UUID='12345678-1234-1234-1234-123456789ABC', DeveloperCertificates=[b'fixture'],
                    Entitlements={'application-identifier': 'OLDPREFIX1.ru.tyotya.nanny.ios',
                                  'get-task-allow': False, 'aps-environment': 'production'})

    def test_upload_sdk_floor(self):
        verify('Xcode 26.2\nBuild version 17C52', '26.2')
        for xcode, sdk in [('Xcode 16.4', '18.5'), ('Xcode 26.0', '26.0'), ('Xcode 26.2', '18.5')]:
            with self.assertRaises(RuntimeError):
                verify(xcode, sdk)

    def test_matching_distribution_with_legacy_app_prefix(self):
        self.assertEqual(validate_profile(self.profile(), 'ABCDEF1234'), self.profile()['UUID'])

    def test_wrong_team_wildcard_expired_development_or_no_apns_denied(self):
        cases = []
        p=self.profile(); p['TeamIdentifier']=['OTHER12345']; cases.append(p)
        p=self.profile(); p['Entitlements']['application-identifier']='OLDPREFIX1.*'; cases.append(p)
        p=self.profile(); p['ExpirationDate']=datetime.datetime(2000,1,1); cases.append(p)
        p=self.profile(); p['Entitlements']['get-task-allow']=True; cases.append(p)
        p=self.profile(); p['Entitlements']['aps-environment']='development'; cases.append(p)
        p=self.profile(); p['ProvisionedDevices']=['fixture']; cases.append(p)
        p=self.profile(); p['ProvisionsAllDevices']=True; cases.append(p)
        p=self.profile(); p['DeveloperCertificates']=[]; cases.append(p)
        for profile in cases:
            with self.assertRaises(RuntimeError):
                validate_profile(profile, 'ABCDEF1234')


if __name__ == '__main__':
    unittest.main()
