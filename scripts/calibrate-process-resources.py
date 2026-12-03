#!/usr/bin/env python3
"""Finite owned native calibration. Explicit output root must be new."""
import argparse
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import time
import process_resources as resources

def line(child,seconds=8):
    if not select.select([child.stdout],[],[],seconds)[0]:raise RuntimeError('Owned fixture timed out')
    value=child.stdout.readline(4096)
    if not value.endswith(b'\n'):raise RuntimeError('Owned fixture returned no complete record')
    return json.loads(value)

def calibrate(a):
    root=a.output.resolve();root.mkdir(mode=0o700,parents=False,exist_ok=False)
    source=Path(__file__).resolve().parent
    protocol={'format':'OSwind explicit-process calibration protocol v6','cases':[['four',4,6],['single',1,6],['fallback',1,4],['idle',0,6]],'samples':5,'intervalMS':1000,'workSeconds':3,'idleLeadSeconds':.5,'CPUAbsoluteToleranceSeconds':.1,'CPURelativeTolerance':.02,'preventIdleSleep':a.prevent_idle_sleep,'scopes':['Owned CPU-only workload, independently timed getrusage vs PID Mach ticks','Positive energy responsiveness only; no GPU, device, battery or calibrated joule accuracy','No history, capture, permissions or process enumeration. Optional explicit temporary caffeinate -is assertion is owned and reaped.','Five preceding failures retained. Window shortened to 4s with 3s work and 0.5s lead/tail. Sampler resumes once after a delayed slot without catch-up bursts. Clock gaps remain in raw and summary data; CPU-unit qualification does not qualify uninterrupted cadence or power.'],'sources':{name:resources.file_sha256(source/name) for name in ['process-resource-sampler.c','process-resource-fixture.c','process_resources.py','calibrate-process-resources.py']}}
    (root/'protocol.json').write_text(json.dumps(protocol,indent=2)+'\n')
    env={k:os.environ[k] for k in ['PATH','HOME','TMPDIR','LANG','SDKROOT','DEVELOPER_DIR','CPATH','LIBRARY_PATH','MACOSX_DEPLOYMENT_TARGET','__CF_USER_TEXT_ENCODING'] if k in os.environ}
    for name in ['process-resource-sampler','process-resource-fixture']:
        with (root/(name+'-build.log')).open('wb') as log:
            subprocess.run(['clang','-std=c11','-Wall','-Wextra','-Werror','-O2',str(source/(name+'.c')),'-o',str(root/name)],stdout=log,stderr=log,env=env,check=True)
    sampler=root/'process-resource-sampler';digest=resources.file_sha256(sampler);cases=[]
    for name,threads,flavor in protocol['cases']:
        child=subprocess.Popen([str(root/'process-resource-fixture'),str(threads)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=env,bufsize=0)
        try:
            if line(child)!={'state':'ready'}:raise RuntimeError('Owned fixture was not ready')
            with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(resources.observe,sampler,child.pid,root/(name+'.json'),samples=protocol['samples'],interval_ms=protocol['intervalMS'],expected_sha256=digest,max_flavor=flavor)
                end=time.monotonic()+5;raw=root/(name+'.jsonl')
                while not (raw.exists() and raw.stat().st_size):
                    if future.done():future.result()
                    if time.monotonic()>end:raise RuntimeError('No first resource sample')
                    time.sleep(.01)
                time.sleep(.5);child.stdin.write(b'g');child.stdin.flush();independent=line(child)
                (root/(name+'-independent.json')).write_text(json.dumps(independent,indent=2)+'\n')
                report=future.result(timeout=15)
            observed=report['total']['cpuSeconds'];reference=independent['independentCPUSeconds']
            assert independent['state']=='finished' and independent['threads']==threads
            assert abs(observed-reference)<=.1+.02*reference,(name,observed,reference)
            assert report['last']['flavor']==flavor
            if threads==4:assert report['maximumCPUPercentOfOneCore']>200
            if threads and flavor==6:assert report['reportedPositiveEnergyDelta']
            if flavor==4:assert report['total']['modeledCPUJoules'] is None
            child.stdin.write(b'r');child.stdin.flush();assert child.wait(timeout=5)==0
            cases.append({'name':name,'independent':independent,'observedCPUSeconds':observed,'absoluteCPUErrorSeconds':abs(observed-reference),'report':name+'.json','reportSHA256':resources.file_sha256(root/(name+'.json')),'maximumCPUPercentOfOneCore':report['maximumCPUPercentOfOneCore'],'modeledCPUJoules':report['total']['modeledCPUJoules'],'samplerCPUSeconds':report['samplerCPUSeconds'],'samplerMaximumRSSBytes':report['samplerMaximumRSSBytes'],'maximumSleepGapSeconds':report['maximumSleepGapSeconds'],'maximumSampleGapSeconds':report['maximumSampleGapSeconds']})
            print(json.dumps(cases[-1]),flush=True)
        finally:
            resources._reap(child)
            for stream in [child.stdin,child.stdout]:stream.close()
    for name,digest0 in protocol['sources'].items():assert resources.file_sha256(source/name)==digest0
    result={'format':'OSwind explicit-process native calibration v1','passed':True,'protocolSHA256':resources.file_sha256(root/'protocol.json'),'samplerSHA256':digest,'fixtureSHA256':resources.file_sha256(root/'process-resource-fixture'),'host':{key:subprocess.check_output(command,env=env,text=True).strip() for key,command in [('macOS',['sw_vers','-productVersion']),('chip',['sysctl','-n','machdep.cpu.brand_string']),('SDK',['xcrun','--show-sdk-version'])]},'cases':cases,'scope':protocol['scopes']}
    (root/'calibration.json').write_text(json.dumps(result,indent=2)+'\n')

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--output',required=True,type=Path);p.add_argument('--prevent-idle-sleep',action='store_true');a=p.parse_args()
    if sys.platform!='darwin':p.error('Native calibration requires macOS')
    guard=None
    try:
        if a.prevent_idle_sleep:
            guard=subprocess.Popen(['/usr/bin/caffeinate','-is','-w',str(os.getpid())],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env={k:os.environ[k] for k in ['PATH','HOME','TMPDIR','LANG'] if k in os.environ})
            time.sleep(.1)
            if guard.poll() is not None:raise RuntimeError('Owned sleep assertion failed')
        calibrate(a)
    finally:
        if guard is not None:
            resources._reap(guard)
            if a.output.is_dir():(a.output/'awake-guard-cleanup.json').write_text(json.dumps({'ownedChildReaped':guard.returncode is not None,'exitCode':guard.returncode})+'\n')

if __name__=='__main__':main()
