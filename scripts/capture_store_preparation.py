#!/usr/bin/env python3
"""Original simulator screenshots of current product routes; not a full test acceptance."""
import hashlib,json,os,subprocess,time
from pathlib import Path
from capture_simulator import ROOT,APP,BUNDLE,TEXT_TOOL,run,cleanup_device
from prepare_review_simulator import prepared_device
from capture_store_assets import verify_format
prepared=ROOT/'.local-checks/ci/prepared-device.json';meta=json.loads(prepared.read_text());device=prepared_device(prepared,meta['runtime'])
output=ROOT/'.local-checks/ci/app-store-assets'
if output.exists():raise RuntimeError('Refusing to overwrite screenshots')
output.mkdir(parents=True)
run('xcrun','swiftc',str(ROOT/'scripts/verify_capture_text.swift'),'-o',str(TEXT_TOOL),timeout=120)
run('xcrun','simctl','install',device,str(APP),timeout=240)
container=Path(run('xcrun','simctl','get_app_container',device,BUNDLE,'data',timeout=90))
run('xcrun','simctl','ui',device,'appearance','light',timeout=60)
run('xcrun','simctl','status_bar',device,'override','--time','9:41','--dataNetwork','wifi','--wifiMode','active','--wifiBars','3','--batteryState','charged','--batteryLevel','100',optional=True)
captures=[]
for lang,locale in [('ru','ru_RU'),('en','en_US')]:
 (output/lang).mkdir()
 for route in ['owner-control','owner-objects','owner-guests','sounds']:
  run('xcrun','simctl','terminate',device,BUNDLE,optional=True)
  status=container/'Library/Caches/stage-two-status.json';status.unlink(missing_ok=True)
  run('xcrun','simctl','launch',device,BUNDLE,'--stage-two',route,'-AppleLanguages','('+lang+')','-AppleLocale',locale,'-entrixy.language',lang,timeout=180)
  deadline=time.monotonic()+180
  while not status.exists():
   if time.monotonic()>deadline:raise RuntimeError('Route readiness timeout: '+route)
   time.sleep(.5)
  state=json.loads(status.read_text())
  if not(state.get('ready') is True and state.get('product_routes') is True and state.get('route')==route and state.get('journal')==0):raise RuntimeError('Unexpected route state')
  image=output/lang/(route+'.jpg');expected=['Настройки','Гости'] if lang=='ru' else ['Settings','Guests'];deadline=time.monotonic()+90
  while True:
   run('xcrun','simctl','io',device,'screenshot','--type=jpeg',str(image))
   check=subprocess.run([str(TEXT_TOOL),str(image),*expected],capture_output=True,text=True,timeout=60)
   if check.returncode==0:break
   if check.returncode!=1 or time.monotonic()>deadline:raise RuntimeError('Visible product text not verified: '+route)
   time.sleep(1)
  props={}
  for line in subprocess.check_output(['sips','-g','format','-g','hasAlpha','-g','pixelWidth','-g','pixelHeight',str(image)],text=True,timeout=30).splitlines()[1:]:
   k,sep,v=line.strip().partition(': ')
   if sep:props[k]=v
  verify_format(props)
  captures.append({'file':str(image.relative_to(output)),'language':lang,'route':route,'sha256':hashlib.sha256(image.read_bytes()).hexdigest(),'format':props,'original_simctl_output':True,'isolated_product_route':state})
(output/'manifest.json').write_text(json.dumps({'source_sha':os.environ.get('GITHUB_SHA'),'application_base_native_sha':'126e067490167e979643450b56f372c40685c44f','application_base_public_sha':'de12d0c2838ac331901baeb5a29d90dbff3a4d53','runtime':meta['runtime'],'captures':captures,'complete':len(captures)==8,'full_test_suite_rerun':False,'signed_release':False},indent=2)+'\n')
cleanup_device(device)
