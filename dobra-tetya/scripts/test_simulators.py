#!/usr/bin/env python3
"""Fresh job-owned simulators; cold UI readiness before compiler memory pressure."""
import json, os, plistlib, shutil, struct, subprocess, sys, time, uuid
from pathlib import Path

def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, **kwargs)
def output(*args):
    return subprocess.check_output(args, text=True).strip()
def cleanup(device):
    for action in ['shutdown','delete']:
        try: subprocess.run(['xcrun','simctl',action,device],check=False,timeout=30)
        except subprocess.TimeoutExpired: print('Cleanup timed out:',action,device,flush=True)
def ready_frame(device, model):
    run('xcrun','simctl','ui',device,'appearance','light',timeout=180)
    target=Path('.local-checks/logs')/(model+'-environment-health.png')
    run('xcrun','simctl','io',device,'screenshot','--type=png',str(target),timeout=120)
    data=target.read_bytes()
    if data[:8]!=b'\x89PNG\r\n\x1a\n' or len(data)<24 or min(struct.unpack('>II',data[16:24]))<=0:
        raise RuntimeError('Simulator compositor did not produce a valid frame')
def create_ready_device(model, device_type, runtime):
    for attempt in range(2):
        device=output('xcrun','simctl','create','Tyotya-QA-'+model,device_type,runtime)
        try:
            print('Preparing simulator',model,'attempt',attempt+1,flush=True)
            run('xcrun','simctl','boot',device)
            run('xcrun','simctl','bootstatus',device,'-b',timeout=600)
            ready_frame(device,model)
            return device
        except (RuntimeError,subprocess.CalledProcessError,subprocess.TimeoutExpired):
            cleanup(device)
            if attempt==1: raise
            if os.environ.get('GITHUB_ACTIONS')=='true':
                subprocess.run(['killall','-9','com.apple.CoreSimulator.CoreSimulatorService'],check=False)

def main():
    source=os.environ.get('GITHUB_SHA') or output('git','rev-parse','HEAD')
    prepared=Path('.local-checks/logs/prepared-simulator.json')
    if '--cleanup-prepared' in sys.argv:
        if prepared.exists():
            item=json.loads(prepared.read_text());uuid.UUID(item['device'])
            if item['source_sha']!=source: raise RuntimeError('Different source owns simulator')
            cleanup(item['device']);prepared.unlink()
        return
    Path('.local-checks/logs').mkdir(parents=True,exist_ok=True)
    sdk=output('xcrun','--sdk','iphonesimulator','--show-sdk-version')
    runtimes=json.loads(output('xcrun','simctl','list','runtimes','-j'))['runtimes']
    matching=[r for r in runtimes if r.get('isAvailable') and '.iOS-' in r['identifier'] and (r['version']==sdk or r['version'].startswith(sdk+'.'))]
    if not matching: raise RuntimeError('No simulator runtime matching active SDK '+sdk)
    runtime=matching[0]['identifier'];print('Simulator SDK/runtime:',sdk,runtime,flush=True)
    types=json.loads(output('xcrun','simctl','list','devicetypes','-j'))['devicetypes']
    ipad=next((t['identifier'] for t in types if '.iPad-Pro-13-inch-M4' in t['identifier']),None)
    if not ipad: raise RuntimeError('Required iPad simulator absent')
    devices=[('iPhone-16','com.apple.CoreSimulator.SimDeviceType.iPhone-16'),('iPhone-11','com.apple.CoreSimulator.SimDeviceType.iPhone-11'),('iPhone-16-Pro-Max','com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro-Max'),('iPad-Pro-13',ipad)]
    selected=os.environ.get('DT_TEST_DEVICE')
    if selected:
        devices=[item for item in devices if item[0]==selected]
        if not devices: raise RuntimeError('Unknown simulator selection')
    if prepared.exists():
        item=json.loads(prepared.read_text());uuid.UUID(item['device'])
        if item['source_sha']!=source or item['runtime']!=runtime or item['model']!=devices[0][0]: raise RuntimeError('Prepared simulator belongs to another scenario')
        rows=json.loads(output('xcrun','simctl','list','devices','-j'))['devices'].get(runtime,[])
        if not any(r['udid']==item['device'] and r['state']=='Booted' and r['name'].startswith('Tyotya-QA-') for r in rows): raise RuntimeError('Prepared simulator not ready')
        first=item['device'];ready_frame(first,devices[0][0])
    else:
        if os.environ.get('GITHUB_ACTIONS')=='true': subprocess.run(['xcrun','simctl','shutdown','all'],check=False,timeout=30)
        first=create_ready_device(*devices[0],runtime)
        prepared.write_text(json.dumps({'device':first,'model':devices[0][0],'runtime':runtime,'source_sha':source,'product_screenshot':False}))
    if '--prepare-only' in sys.argv: return
    entitlements=Path('.local-checks/simulator.entitlements').resolve()
    entitlements.write_bytes(plistlib.dumps({'application-identifier':'TYOTYASIM1.ru.tyotya.nanny.ios','keychain-access-groups':['TYOTYASIM1.ru.tyotya.nanny.ios'],'get-task-allow':True}))
    manifests=[]
    try:
        run('xcodebuild','-workspace','ios/Runner.xcworkspace','-scheme','Runner','-configuration','Debug','-destination','generic/platform=iOS Simulator','CODE_SIGNING_ALLOWED=YES','CODE_SIGN_IDENTITY=-','CODE_SIGN_STYLE=Manual','DEVELOPMENT_TEAM=','PROVISIONING_PROFILE_SPECIFIER=','CODE_SIGNING_REQUIRED=NO','CODE_SIGN_ENTITLEMENTS='+str(entitlements),'-quiet','build-for-testing',timeout=1500)
        for model, device_type in devices:
            device=first if model==devices[0][0] else create_ready_device(model,device_type,runtime)
            try:
                run('xcrun','simctl','status_bar',device,'override','--time','9:41','--dataNetwork','wifi','--wifiMode','active','--wifiBars','3','--batteryState','charged','--batteryLevel','100')
                run('xcodebuild','-workspace','ios/Runner.xcworkspace','-scheme','Runner','-configuration','Debug','-destination','platform=iOS Simulator,id='+device,'-resultBundlePath','.local-checks/logs/'+model+'.xcresult','CODE_SIGNING_ALLOWED=YES','CODE_SIGN_IDENTITY=-','CODE_SIGN_STYLE=Manual','DEVELOPMENT_TEAM=','PROVISIONING_PROFILE_SPECIFIER=','CODE_SIGNING_REQUIRED=NO','CODE_SIGN_ENTITLEMENTS='+str(entitlements),'-parallel-testing-enabled','NO','test-without-building',timeout=900)
                container=Path(output('xcrun','simctl','get_app_container',device,'ru.tyotya.nanny.ios','data'))
                for name in ['00-launch-storyboard','01-guest','02-native-settings','03-network-error']:
                    frame=container/'Documents'/'qa-screenshots'/(name+'.png')
                    if not frame.is_file(): raise RuntimeError('Expected native frame absent: '+name)
                    shutil.copyfile(frame,'.local-checks/logs/'+model+'-'+name+'.png')
                run('xcrun','simctl','launch',device,'ru.tyotya.nanny.ios')
                run('xcrun','simctl','io',device,'screenshot','.local-checks/logs/'+model+'-launch.png')
                time.sleep(25)
                run('xcrun','simctl','io',device,'screenshot','.local-checks/logs/'+model+'-guest-after-load.png')
                manifests.append({'model':model,'runtime':runtime,'udid':device,'native_tests':'passed','signing':'ad-hoc simulator only'})
            finally:
                cleanup(device)
                if model==devices[0][0]: prepared.unlink(missing_ok=True)
                Path('.local-checks/logs/devices.json').write_text(json.dumps(manifests,indent=2)+'\n')
    finally:
        if prepared.exists(): cleanup(first);prepared.unlink()
if __name__=='__main__': main()
