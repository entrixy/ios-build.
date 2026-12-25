"""Guard against application provisioning leaking into dependency targets."""
import ast
import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / 'ios/Runner.xcodeproj/project.pbxproj'
STANDARD = {'CODE_SIGN_STYLE', 'CODE_SIGN_IDENTITY', 'DEVELOPMENT_TEAM',
            'PROVISIONING_PROFILE_SPECIFIER', 'OTHER_CODE_SIGN_FLAGS'}
INPUTS = {'DT_RUNNER_TEAM': 'CP46V8S2XP', 'DT_RUNNER_SIGN_STYLE': 'Manual',
          'DT_RUNNER_SIGN_IDENTITY': 'Apple Distribution',
          'DT_RUNNER_PROFILE': '11111111-2222-3333-4444-555555555555',
          'DT_RUNNER_SIGN_FLAGS': '--keychain /tmp/scope-fixture.keychain-db'}


class SigningScopeTest(unittest.TestCase):
    def test_only_runner_release_consumes_signing_inputs(self):
        project = PROJECT.read_text()
        configurations = re.findall(
            r'([A-F0-9]{24}) /\* (\w+) \*/ = \{\n\s*isa = XCBuildConfiguration;(.*?)\n\t\t\};',
            project, re.S)
        consumers = [(uid, name, body) for uid, name, body in configurations
                     if '$(DT_RUNNER_' in body]
        self.assertEqual([(uid, name) for uid, name, _ in consumers],
                         [('97C147071CF9000F007C117D', 'Release')])
        runner_list = project.split('Build configuration list for PBXNativeTarget "Runner"')[1]
        self.assertIn('97C147071CF9000F007C117D /* Release */', runner_list)
        body = consumers[0][2]
        for variable in INPUTS:
            self.assertIn('$(' + variable + ')', body)
        self.assertIn('APS_ENVIRONMENT = production;', body)
        self.assertIn('CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;', body)

    def test_archive_has_no_global_standard_signing_overrides(self):
        tree = ast.parse((ROOT / 'scripts/build_signed_ipa.py').read_text())
        commands = [node.args[0] for node in ast.walk(tree)
                    if isinstance(node, ast.Call) and isinstance(node.func, ast.Name)
                    and node.func.id == 'run' and node.args
                    and isinstance(node.args[0], ast.List)]
        archive = [node for node in commands if any(isinstance(x, ast.Constant)
                   and x.value == 'archive' for x in node.elts)]
        self.assertEqual(len(archive), 1)
        strings = [n.value for n in ast.walk(archive[0])
                   if isinstance(n, ast.Constant) and isinstance(n.value, str)]
        for standard in STANDARD:
            self.assertFalse(any(value.startswith(standard + '=') for value in strings), standard)
        for variable in INPUTS:
            self.assertTrue(any(value.startswith(variable + '=') for value in strings), variable)
        no_codesign = [node for node in commands if any(isinstance(x, ast.Constant)
                       and x.value == '--no-codesign' for x in node.elts)]
        self.assertEqual(len(no_codesign), 1)
        self.assertIn('--config-only', [n.value for n in no_codesign[0].elts
                                       if isinstance(n, ast.Constant)])


def check_resolved_xcode_settings():
    # No credentials or real profile; inspect Xcode's actual setting expansion only.
    result = subprocess.run(['xcodebuild', '-workspace', 'ios/Runner.xcworkspace',
                             '-scheme', 'Runner', '-configuration', 'Release',
                             '-sdk', 'iphoneos', '-showBuildSettings', '-json',
                             *[key + '=' + value for key, value in INPUTS.items()]],
                            cwd=ROOT, text=True, capture_output=True)
    if result.returncode:
        print(result.stderr, file=sys.stderr)
        raise RuntimeError('Xcode setting resolution failed')
    targets = json.loads(result.stdout)
    runner = [target['buildSettings'] for target in targets if target['target'] == 'Runner']
    assert len(runner) == 1, 'Runner settings missing'
    settings = runner[0]
    for key, value in {'CODE_SIGN_STYLE': 'Manual', 'DEVELOPMENT_TEAM': INPUTS['DT_RUNNER_TEAM'],
                       'CODE_SIGN_IDENTITY': INPUTS['DT_RUNNER_SIGN_IDENTITY'],
                       'PROVISIONING_PROFILE_SPECIFIER': INPUTS['DT_RUNNER_PROFILE'],
                       'APS_ENVIRONMENT': 'production'}.items():
        assert settings.get(key) == value, key
    for target in targets:
        if target['target'] != 'Runner':
            assert target['buildSettings'].get('PROVISIONING_PROFILE_SPECIFIER', '') != INPUTS['DT_RUNNER_PROFILE'], target['target']
    print('Xcode resolves Distribution settings only for Runner/Release')


if __name__ == '__main__':
    if '--check-xcode' in sys.argv:
        check_resolved_xcode_settings()
    else:
        unittest.main()
