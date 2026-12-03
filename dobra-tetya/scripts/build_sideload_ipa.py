#!/usr/bin/env python3
"""Package a device arm64 Release IPA for signing by Sideloadly/AltStore. No APNs."""
import hashlib,json,os,plistlib,shutil,subprocess,zipfile
from pathlib import Path
from check_apple_toolchain import verify

def output(*args):return subprocess.check_output(args,text=True).strip()
def main():
    verify(output('xcodebuild','-version'),output('xcrun','--sdk','iphoneos','--show-sdk-version'))
    env=dict(os.environ,DT_SIDELOAD_NO_PUSH='1')
    env.pop('DT_FIREBASE_PLIST',None)
    subprocess.run(['flutter','build','ipa','--release','--no-codesign','--build-number','50'],env=env,check=True)
    archive=Path('build/ios/archive/Runner.xcarchive')
    app=archive/'Products/Applications/Runner.app'
    info=plistlib.loads((app/'Info.plist').read_bytes())
    assert info['CFBundleIdentifier']=='ru.tyotya.nanny.ios'
    assert info['CFBundleVersion']=='50'
    assert info['DTSDKName'].startswith('iphoneos26')
    assert output('lipo','-archs',str(app/info['CFBundleExecutable']))=='arm64'
    assert not (app/'GoogleService-Info.plist').exists(), 'Sideload build must not bundle a fake Firebase config'
    assert not (app/'embedded.mobileprovision').exists(), 'Expected unsigned archive'
    assert (app/'PrivacyInfo.xcprivacy').is_file()
    symbols=output('nm','-gj',str(app/info['CFBundleExecutable']))
    for helper in ['showNativeSettingsForTests','showNetworkFailureForTests','retryNetworkForTests']:
        assert helper not in symbols
    target=Path('build/ios/sideload')
    target.mkdir(parents=True,exist_ok=True)
    payload=target/'Payload'
    if payload.exists(): shutil.rmtree(payload)
    payload.mkdir()
    shutil.copytree(app,payload/'Runner.app',symlinks=True)
    name='dobraya-tetya-ios-1.1.44-50-sideload.ipa'
    subprocess.run(['/usr/bin/zip','-qry',name,'Payload'],cwd=target,check=True)
    ipa=target/name
    with zipfile.ZipFile(ipa) as z:
        assert z.testzip() is None
        assert 'Payload/Runner.app/Info.plist' in z.namelist()
        assert 'Payload/Runner.app/Runner' in z.namelist()
    result=dict(source_sha=os.environ.get('GITHUB_SHA'),version=info['CFBundleShortVersionString'],build=info['CFBundleVersion'],sdk=info['DTSDKName'],architecture='arm64',sha256=hashlib.sha256(ipa.read_bytes()).hexdigest(),size=ipa.stat().st_size,signing='sign on installation via Sideloadly or AltStore',push_available=False,physical_device_tested=False)
    (target/'result.json').write_text(json.dumps(result,indent=2)+'\n')
    shutil.rmtree(payload)
    print(json.dumps(result,indent=2))
if __name__=='__main__':main()
