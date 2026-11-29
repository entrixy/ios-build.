#!/usr/bin/env python3
"""Prepare and retain one healthy, job-owned simulator BEFORE compiling the app."""
import argparse
import json
import os
from pathlib import Path
import platform
import struct
import subprocess
import uuid
from capture_simulator import create_booted_device, cleanup_device, run


def source_sha():
    return os.environ.get('GITHUB_SHA') or subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip()

def runtime_metadata_before_scenarios():
    """One bounded recovery for the observed hosted cold-service metadata stall.

    Only initial preparation calls this, before creating a device or installing
    an app. Reuse/cleanup checks after scenarios must never restart the service.
    """
    command = ['xcrun','simctl','list','runtimes','--json']
    try:
        raw = subprocess.check_output(command,text=True,timeout=60)
    except subprocess.TimeoutExpired:
        if os.environ.get('GITHUB_ACTIONS') != 'true':
            raise
        print('Initial runtime list timed out; restarting disposable hosted CoreSimulator once before scenarios',flush=True)
        run('killall','-9','com.apple.CoreSimulator.CoreSimulatorService',timeout=15,optional=True)
        # A fresh hosted service can still be migrating its runtime catalogue.
        # Give this same second query a bounded cold-start deadline; no third
        # attempt, no restart after scenarios, and no bypass of renderer health.
        raw = subprocess.check_output(command,text=True,timeout=180)
    return json.loads(raw)


def capture_health_frame(device, frame):
    # Renderer readiness belongs to the same bounded cold-boot recovery as the
    # appearance service. No app has been installed or scenario started yet.
    frame.unlink(missing_ok=True)
    run('xcrun','simctl','io',device,'screenshot','--type=png',str(frame),timeout=90)
    data = frame.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n' or len(data) < 29:
        raise RuntimeError('Simulator UI did not produce a native frame')
    width,height = struct.unpack('>II',data[16:24])
    if min(width,height) <= 0:
        raise RuntimeError('Empty simulator frame')


def prepared_device(path, runtime, *, check_ui=True, missing_ok=False):
    report = json.loads(Path(path).read_text())
    if report.get('source_sha') != source_sha() or report.get('runtime') != runtime:
        raise RuntimeError('Prepared simulator does not belong to this source/runtime')
    device = report['device']; uuid.UUID(device)
    devices = json.loads(subprocess.check_output(['xcrun','simctl','list','devices','--json'],text=True,timeout=60))['devices']
    owned = next((row for row in devices.get(runtime,[]) if row['udid'] == device),None)
    if owned is None and missing_ok:
        return None
    if not owned or not owned['name'].startswith('Entrixy preview ') or owned.get('deviceTypeIdentifier') != 'com.apple.CoreSimulator.SimDeviceType.iPhone-16':
        raise RuntimeError('Refusing to use or remove an unowned simulator')
    if check_ui:
        if owned['state'] != 'Booted':
            raise RuntimeError('Prepared simulator is no longer booted')
        run('xcrun','simctl','ui',device,'appearance','light',timeout=60)
    return device


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path,default=Path('.local-checks/ci/prepared-device.json'))
    parser.add_argument('--cleanup',action='store_true')
    args = parser.parse_args()
    if args.cleanup:
        if args.output.exists():
            report = json.loads(args.output.read_text())
            device = prepared_device(args.output,report['runtime'],check_ui=False,missing_ok=True)
            if device:
                cleanup_device(device)
        return
    if args.output.exists():
        raise RuntimeError('Do not overwrite or mix prepared simulator evidence')
    args.output.parent.mkdir(parents=True,exist_ok=True)
    print('Reading installed iOS SDK/runtime metadata with a bounded deadline',flush=True)
    sdk = subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-version'],text=True,timeout=60).strip()
    runtimes = runtime_metadata_before_scenarios()
    (args.output.parent/'simulator-runtimes.json').write_text(json.dumps(runtimes,indent=2)+'\n')
    runtime = next(r['identifier'] for r in runtimes['runtimes'] if r.get('isAvailable') and '.iOS-' in r['identifier'] and (r['version'] == sdk or r['version'].startswith(sdk+'.')))
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        # The disposable runner owns every device here; never do this on a
        # developer's Mac. Finish migrations before compiler memory pressure.
        run('xcrun','simctl','shutdown','all',timeout=30,optional=True)
    frame = args.output.parent/'simulator-preflight.png'
    device = create_booted_device('isolated review','com.apple.CoreSimulator.SimDeviceType.iPhone-16',runtime,appearance='light',
                                 readiness_probe=lambda device: capture_health_frame(device,frame))
    try:
        data = frame.read_bytes()
        width,height = struct.unpack('>II',data[16:24])
        report = dict(kind='simulator-health-only',source_sha=source_sha(),runtime=runtime,sdk=sdk,
                      architecture=platform.machine(),device=device,width=width,height=height,
                      product_screenshot=False,app_scenarios_started=False)
        args.output.write_text(json.dumps(report,indent=2)+'\n')
        print(json.dumps(report),flush=True)
    except BaseException:
        cleanup_device(device)
        raise


if __name__ == '__main__':
    main()
