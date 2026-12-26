#!/usr/bin/env python3
"""Synthetic negative tests for profile scope. No Apple keys or profiles required."""
import copy
import datetime as dt
import unittest
from archive_app_store import BUNDLES, TEAM, GROUP, check_profile, check_entitlements


class SigningContract(unittest.TestCase):
    def profile(self, target='Entrixy'):
        bundle, name, uuid = BUNDLES[target]
        e = {'application-identifier':TEAM+'.'+bundle, 'com.apple.developer.team-identifier':TEAM,
             'get-task-allow':False, 'com.apple.security.application-groups':[GROUP]}
        if target == 'Entrixy':
            e.update({'aps-environment':'production', 'com.apple.developer.networking.wifi-info':True,
                      'com.apple.developer.associated-domains':['*']})
        return {'Name':name, 'UUID':uuid, 'TeamIdentifier':[TEAM], 'ApplicationIdentifierPrefix':[TEAM],
                'Platform':['iOS'], 'ExpirationDate':dt.datetime(2099,1,1), 'DeveloperCertificates':[b'synthetic-not-a-real-certificate'],
                'Entitlements':e}

    def test_selected_main_and_widget_profiles_accepted(self):
        for target in BUNDLES:
            check_profile(self.profile(target), target)

    def test_wrong_profiles_rejected(self):
        p = self.profile()
        cases = [('Name','Dobraya profile'), ('UUID',BUNDLES['EntrixyWidget'][2]), ('TeamIdentifier',['OTHER']),
                 ('ApplicationIdentifierPrefix',['OTHER']), ('Platform',['tvOS']), ('ProvisionedDevices',['test-device']),
                 ('ProvisionsAllDevices',True), ('ExpirationDate',dt.datetime(2000,1,1)), ('DeveloperCertificates',[])]
        for key, value in cases:
            with self.subTest(key=key):
                wrong=copy.deepcopy(p); wrong[key]=value
                with self.assertRaises(RuntimeError): check_profile(wrong,'Entrixy')

    def test_wrong_main_entitlements_rejected(self):
        e=self.profile()['Entitlements']
        for key,value in [('application-identifier',TEAM+'.com.entrixy.ios.CP46V8S2XP'),
                          ('com.apple.developer.team-identifier','OTHER'), ('get-task-allow',True),
                          ('com.apple.security.application-groups',['group.other']), ('aps-environment','development'),
                          ('com.apple.developer.networking.wifi-info',False),
                          ('com.apple.developer.associated-domains',['applinks:other.invalid'])]:
            with self.subTest(key=key):
                wrong=copy.deepcopy(e);wrong[key]=value
                with self.assertRaises(RuntimeError): check_entitlements(wrong,BUNDLES['Entrixy'][0],profile=True)

    def test_signed_app_cannot_use_wildcard_domains(self):
        e=self.profile()['Entitlements']
        with self.assertRaises(RuntimeError): check_entitlements(e,BUNDLES['Entrixy'][0],profile=False)
        e['com.apple.developer.associated-domains']=['applinks:entrixy.com']
        check_entitlements(e,BUNDLES['Entrixy'][0],profile=False)

    def test_widget_profile_cannot_sign_main(self):
        with self.assertRaises(RuntimeError): check_profile(self.profile('EntrixyWidget'),'Entrixy')
        e=self.profile('EntrixyWidget')['Entitlements'];e['aps-environment']='production'
        with self.assertRaises(RuntimeError): check_entitlements(e,BUNDLES['EntrixyWidget'][0],profile=False)


if __name__ == '__main__': unittest.main()
