import importlib.util,tempfile
from pathlib import Path
spec=importlib.util.spec_from_file_location('config',Path(__file__).resolve().parents[1]/'scripts/prepare_ios_config.py');module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
with tempfile.TemporaryDirectory() as d:
    env=dict(TARGET_BUILD_DIR=d,UNLOCALIZED_RESOURCES_FOLDER_PATH='Runner.app',CONFIGURATION='Release',PLATFORM_NAME='iphoneos',PRODUCT_BUNDLE_IDENTIFIER='ru.tyotya.nanny.ios',DT_SIDELOAD_NO_PUSH='1',CODE_SIGNING_ALLOWED='NO')
    target=Path(d)/'Runner.app/GoogleService-Info.plist';target.parent.mkdir();target.write_text('stale fixture')
    module.prepare(env);assert not target.exists()
    for overrides in [dict(CODE_SIGNING_ALLOWED='YES'),dict(DT_SIDELOAD_NO_PUSH='0')]:
        try:module.prepare(dict(env,**overrides))
        except RuntimeError:pass
        else:raise AssertionError('Signed/normal release must still require real Firebase config')
print('PASS sideload omits Firebase; normal/signed release checks remain enforced')
