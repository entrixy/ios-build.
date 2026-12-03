#!/usr/bin/env python3
"""Record built resources and privacy declarations, never config values or credentials."""
import json
import plistlib
from pathlib import Path

app = Path('build/ios/iphonesimulator/Runner.app')
if not app.is_dir():
    raise SystemExit('Simulator app is absent')
manifests = []
for path in sorted(app.rglob('PrivacyInfo.xcprivacy')):
    with path.open('rb') as f:
        data = plistlib.load(f)
    manifests.append(dict(path=str(path.relative_to(app)),
                          accessed=data.get('NSPrivacyAccessedAPITypes', []),
                          collected=data.get('NSPrivacyCollectedDataTypes', [])))
if not any(m['path'] == 'PrivacyInfo.xcprivacy' for m in manifests):
    raise SystemExit('App privacy manifest is not bundled')
output = dict(manifests=manifests, firebase_config_bundled=(app/'GoogleService-Info.plist').exists(),
              frameworks=[p.name for p in sorted((app/'Frameworks').glob('*.framework'))],
              note='Native/SDK build inventory; not a complete App Store privacy label audit of WebView/server flows')
target = Path('.local-checks/logs/build-inventory.json')
target.parent.mkdir(parents=True, exist_ok=True)
target.write_text(json.dumps(output, indent=2)+'\n')
print(f'Build inventory: {len(manifests)} privacy manifests; config values excluded')
