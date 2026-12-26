#!/usr/bin/env python3
"""Original current-product screenshots in seven languages and two iPhone sizes."""
import hashlib,json,os,re,subprocess,time
from pathlib import Path
from capture_simulator import ROOT,APP,BUNDLE,TEXT_TOOL,run,cleanup_device,create_booted_device
from prepare_review_simulator import prepared_device
prepared=ROOT/'.local-checks/ci/prepared-device.json';meta=json.loads(prepared.read_text());first=prepared_device(prepared,meta['runtime'])
output=ROOT/'.local-checks/ci/app-store-assets'
if output.exists():raise RuntimeError('Refusing to overwrite screenshots')
output.mkdir(parents=True)
if not TEXT_TOOL.is_file():raise RuntimeError('Compile OCR helper before booting the simulator')
captures=[]
def save_manifest(complete=False):
 (output/'manifest.json').write_text(json.dumps({'source_sha':'fb173198a591e386a3de41a95461c70a44d3c5c3','application_native_sha':'73f232c6639a84222ff769f734ac296468d30193','capture_verification_sha':os.environ.get('GITHUB_SHA'),'compiled_product_run':51963370528,'app_and_tests_unchanged':True,'runtime':meta['runtime'],'captures':captures,'complete':complete,'expected_count':56,'full_test_suite_rerun':False,'signed_release':False},indent=2)+'\n')
save_manifest()
lang_locales=[('ru','ru_RU'),('en','en_US'),('de','de_DE'),('es','es_ES'),('fr','fr_FR'),('pt','pt_PT'),('zh','zh_CN')]
for size,model,width,height in [('medium','iPhone-16',1179,2556),('large','iPhone-16-Pro-Max',1320,2868)]:
 device=first if size=='medium' else create_booted_device('store large','com.apple.CoreSimulator.SimDeviceType.'+model,meta['runtime'],appearance='light')
 try:
  run('xcrun','simctl','install',device,str(APP),timeout=240)
  container=Path(run('xcrun','simctl','get_app_container',device,BUNDLE,'data',timeout=90))
  run('xcrun','simctl','ui',device,'appearance','light',timeout=60)
  run('xcrun','simctl','status_bar',device,'override','--time','9:41','--dataNetwork','wifi','--wifiMode','active','--wifiBars','3','--batteryState','charged','--batteryLevel','100',optional=True)
  for lang,locale in lang_locales:
   folder=output/size/lang;folder.mkdir(parents=True)
   resources=(ROOT/'App/Resources'/(lang+'.lproj/Product.strings')).read_text()
   for route in ['owner-control','owner-objects','owner-guests','sounds']:
    expected_keys=['settings_sound_master_volume','settings_sound_event_tap'] if route=='sounds' else ['tab_settings','tab_guests']
    expected=[re.search(r'^"'+k+r'" = "(.*)";',resources,re.M)[1] for k in expected_keys]
    run('xcrun','simctl','terminate',device,BUNDLE,optional=True)
    status=container/'Library/Caches/stage-two-status.json';status.unlink(missing_ok=True)
    run('xcrun','simctl','launch',device,BUNDLE,'--stage-two',route,'-AppleLanguages','('+lang+')','-AppleLocale',locale,'-entrixy.language',lang,timeout=180)
    deadline=time.monotonic()+180
    while not status.exists():
     if time.monotonic()>deadline:raise RuntimeError('Route readiness timeout: '+route)
     time.sleep(.5)
    state=json.loads(status.read_text())
    if not(state.get('ready') is True and state.get('product_routes') is True and state.get('route')==route and state.get('journal')==0):raise RuntimeError('Unexpected route state')
    image=folder/(route+'.jpg');deadline=time.monotonic()+90
    while True:
     run('xcrun','simctl','io',device,'screenshot','--type=jpeg',str(image))
     env=dict(os.environ,ENTRIXY_CAPTURE_LANG=lang);check=subprocess.run([str(TEXT_TOOL),str(image),*expected],capture_output=True,text=True,timeout=60,env=env)
     (folder/(route+'-ocr.json')).write_text(check.stdout)
     if check.returncode==0:break
     if check.returncode!=1 or time.monotonic()>deadline:raise RuntimeError('Visible localized product text not verified: '+lang+'/'+route)
     time.sleep(1)
    props={}
    for line in subprocess.check_output(['sips','-g','format','-g','hasAlpha','-g','pixelWidth','-g','pixelHeight',str(image)],text=True,timeout=30).splitlines()[1:]:
     k,sep,v=line.strip().partition(': ')
     if sep:props[k]=v
    if not(props.get('format')=='jpeg' and props.get('hasAlpha')=='no' and props.get('pixelWidth')==str(width) and props.get('pixelHeight')==str(height)):raise RuntimeError('Unexpected original image format')
    captures.append({'file':str(image.relative_to(output)),'language':lang,'route':route,'sha256':hashlib.sha256(image.read_bytes()).hexdigest(),'format':props,'original_simctl_output':True,'isolated_product_route':state})
    save_manifest()
 finally:cleanup_device(device)
save_manifest(len(captures)==56)
