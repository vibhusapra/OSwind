#!/usr/bin/env python3
"""Bounded explicit-PID resource observations; modeled CPU energy, not device power."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import re
import select
import signal
import subprocess
import sys
import threading
import time

COUNTERS=('wallNS','continuousTicks','uptimeTicks','processStartTicks','userTicks','systemTicks',
          'instructions','cycles','interruptWakeups','idleWakeups','physicalFootprintBytes',
          'residentBytes','bytesRead','bytesWritten')
ENERGY=('energyNJ','performanceEnergyNJ')
CUMULATIVE=('userTicks','systemTicks','instructions','cycles','interruptWakeups','idleWakeups','bytesRead','bytesWritten')
MAX_BYTES=128*1024*1024

def file_sha256(path):
    digest=hashlib.sha256()
    with Path(path).open('rb') as stream:
        for chunk in iter(lambda:stream.read(65536),b''):digest.update(chunk)
    return digest.hexdigest()

class ResourceError(RuntimeError):
    pass

@contextmanager
def private_output(path,mode):
    descriptor=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    try:stream=os.fdopen(descriptor,mode)
    except BaseException:
        os.close(descriptor)
        raise
    with stream:yield stream

def unsigned(value):
    if type(value) is not str or re.fullmatch(r'0|[1-9][0-9]{0,19}',value) is None or int(value)>2**64-1:
        raise ResourceError('Invalid lossless unsigned counter')
    return int(value)

def snapshot(value,pid,index):
    if type(value) is dict and value.get('type')=='error':
        reasons={'timebase_unavailable','resource_read_failed','target_not_live','target_identity_changed','target_identity_unavailable','wall_clock_unavailable','schedule_overflow','sampling_schedule_missed'}
        reason=value.get('reason')
        if type(reason) is not str or reason not in reasons:reason='invalid_native_error'
        code=value.get('errno') if type(value.get('errno')) is int and 0<=value['errno']<=2**31-1 else None
        raise ResourceError('Native sampler failed: '+reason+' (errno '+str(code)+')')
    if type(value) is not dict or value.get('type')!='snapshot':raise ResourceError('Resource sampler did not return a snapshot')
    if type(value.get('version')) is not int or value['version']!=1 or type(value.get('pid')) is not int or value['pid']!=pid or type(value.get('index')) is not int or value['index']!=index:
        raise ResourceError('Resource snapshot identity/index mismatch')
    if type(value.get('flavor')) is not int or value['flavor'] not in [4,6]:raise ResourceError('Unsupported resource flavor')
    for key in ['timebaseNumerator','timebaseDenominator']:
        if type(value.get(key)) is not int or not 1<=value[key]<=2**32-1:raise ResourceError('Invalid Mach timebase')
    uuid=value.get('imageUUID')
    if type(uuid) is not str or re.fullmatch('[0-9a-f]{32}',uuid) is None or uuid=='0'*32:raise ResourceError('Missing executable identity')
    row={key:value[key] for key in ['version','type','pid','index','flavor','timebaseNumerator','timebaseDenominator','imageUUID']}
    try:
        for key in COUNTERS:unsigned(value[key]);row[key]=value[key]
        if unsigned(row['processStartTicks'])==0:raise ResourceError('Missing process start')
        for key in ENERGY:
            if value['flavor']==4:
                if value[key] is not None:raise ResourceError('Older flavor must not invent energy')
            else:unsigned(value[key])
            row[key]=value[key]
    except KeyError:raise ResourceError('Missing resource counter') from None
    return row

def delta(previous,current):
    for key in ['pid','processStartTicks','imageUUID','flavor','timebaseNumerator','timebaseDenominator']:
        if previous[key]!=current[key]:raise ResourceError('Resource target or clock identity changed')
    for key in CUMULATIVE+ENERGY:
        if current[key] is not None and unsigned(current[key])<unsigned(previous[key]):raise ResourceError('Cumulative resource counter regressed')
    def seconds(ticks):return (ticks*current['timebaseNumerator']//current['timebaseDenominator'])/1e9
    continuous=seconds(unsigned(current['continuousTicks'])-unsigned(previous['continuousTicks']))
    awake=seconds(unsigned(current['uptimeTicks'])-unsigned(previous['uptimeTicks']))
    wall=(unsigned(current['wallNS'])-unsigned(previous['wallNS']))/1e9
    if min(continuous,awake,wall)<=0:raise ResourceError('Resource clocks did not advance')
    cpu_ticks=sum(unsigned(current[k])-unsigned(previous[k]) for k in ['userTicks','systemTicks'])
    cpu=seconds(cpu_ticks)
    energy=None if current['energyNJ'] is None else (unsigned(current['energyNJ'])-unsigned(previous['energyNJ']))/1e9
    return {'seconds':continuous,'awakeSeconds':awake,'wallSeconds':wall,'cpuSeconds':cpu,
            'cpuPercentOfOneCore':cpu/continuous*100,'modeledCPUJoules':energy,
            'modeledCPUWatts':None if energy is None else energy/continuous,
            'clockDivergenceSeconds':abs(wall-continuous),'sleepGapSeconds':max(0,continuous-awake)}

def _reap(child):
    if child.returncode is not None:return
    old=signal.signal(signal.SIGINT,signal.SIG_IGN) if threading.current_thread() is threading.main_thread() else None
    try:
        for method in [child.terminate,child.kill]:
            try:method()
            except ProcessLookupError:pass
            try:child.wait(timeout=2);return
            except subprocess.TimeoutExpired:pass
        child.wait()
    finally:
        if old is not None:signal.signal(signal.SIGINT,old)

def observe(executable,pid,output,*,samples=10,interval_ms=1000,expected_sha256,max_flavor=6):
    executable=Path(executable);output=Path(output)
    if not executable.is_absolute() or not executable.is_file() or not os.access(executable,os.X_OK):raise ValueError('Use an explicit absolute sampler executable')
    if type(pid) is not int or not 1<=pid<=2**31-1 or type(samples) is not int or not 1<=samples<=86401 or type(interval_ms) is not int or not 100<=interval_ms<=10000 or (samples-1)*interval_ms>86400000 or type(max_flavor) is not int or max_flavor not in [4,6]:raise ValueError('Invalid finite resource-observation bounds')
    if output.suffix!='.json':raise ValueError('Use a new .json output and existing parent directory')
    raw_path=output.with_suffix('.jsonl');failure_path=output.with_suffix('.failure.json')
    if any(os.path.lexists(p) for p in [output,raw_path,failure_path]):raise ValueError('Observation outputs must be new')
    if type(expected_sha256) is not str or re.fullmatch('[0-9a-f]{64}',expected_sha256) is None:raise ValueError('Provide the explicitly trusted sampler SHA-256')
    with executable.open('rb') as stream:data=stream.read(16*1024*1024+1)
    if len(data)>16*1024*1024 or hashlib.sha256(data).hexdigest()!=expected_sha256:raise ValueError('Sampler differs from trusted hash')
    begin=time.monotonic();wall=time.time();budget=(samples-1)*interval_ms/1000+15
    env={key:os.environ[key] for key in ['PATH','HOME','TMPDIR','LANG','__CF_USER_TEXT_ENCODING'] if key in os.environ}
    child=None;first=last=None;count=0;total=0;buffer=bytearray();usage=None
    positive_energy=False;max_gap=max_divergence=max_sleep=max_cpu=0.0
    try:
        with private_output(raw_path,'wb') as stream:
            child=subprocess.Popen([str(executable),'--pid',str(pid),'--samples',str(samples),'--interval-ms',str(interval_ms),'--max-flavor',str(max_flavor)],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=env,bufsize=0)
            native_fd=child.stdout.fileno();os.set_blocking(native_fd,False)
            while True:
                remaining=min(budget-(time.monotonic()-begin),budget-(time.time()-wall))
                if remaining<=0:raise ResourceError('Resource observation exceeded its deadline')
                if not select.select([native_fd],[],[],min(1,remaining))[0]:continue
                try:chunk=os.read(native_fd,65536)
                except BlockingIOError:continue
                if not chunk:break
                total+=len(chunk)
                if total>MAX_BYTES:raise ResourceError('Resource stream exceeded byte budget')
                buffer.extend(chunk)
                while b'\n' in buffer:
                    line,_,rest=buffer.partition(b'\n');buffer=bytearray(rest)
                    if len(line)>16384 or count>=samples:raise ResourceError('Resource line/count limit exceeded')
                    try:value=json.loads(line)
                    except (ValueError,RecursionError):raise ResourceError('Invalid resource JSON') from None
                    row=snapshot(value,pid,count)
                    if last:
                        part=delta(last,row)
                        positive_energy=positive_energy or part['modeledCPUJoules'] not in [None,0]
                        max_gap=max(max_gap,part['seconds']);max_divergence=max(max_divergence,part['clockDivergenceSeconds'])
                        max_sleep=max(max_sleep,part['sleepGapSeconds']);max_cpu=max(max_cpu,part['cpuPercentOfOneCore'])
                        if (unsigned(row['continuousTicks'])-unsigned(first['continuousTicks']))*row['timebaseNumerator']/row['timebaseDenominator']/1e9>budget:raise ResourceError('Continuous observation exceeded deadline')
                    row['arrivalAwakeSeconds']=time.monotonic()-begin;row['arrivalWallSeconds']=time.time()-wall
                    stream.write(json.dumps(row,sort_keys=True,allow_nan=False).encode()+b'\n');stream.flush()
                    if first is None:first=row
                    last=row;count+=1
                if len(buffer)>16384:raise ResourceError('Resource partial-line limit exceeded')
            if buffer:raise ResourceError('Resource stream ended with a partial line')
            until=time.monotonic()+max(.01,min(5,budget-(time.monotonic()-begin)))
            while time.monotonic()<until:
                reaped,status,usage=os.wait4(child.pid,os.WNOHANG)
                if reaped:child.returncode=os.waitstatus_to_exitcode(status);break
                time.sleep(.01)
            if child.returncode!=0 or count!=samples:raise ResourceError('Resource child failed or trace is incomplete')
        with executable.open('rb') as stream:after=stream.read(16*1024*1024+1)
        if hashlib.sha256(after).hexdigest()!=expected_sha256:raise ResourceError('Sampler executable changed during observation')
        report={'format':'OSwind explicit-process resources v1','pid':pid,'requestedSamples':samples,'intervalMilliseconds':interval_ms,'samplerSHA256':expected_sha256,'rawTraceSHA256':file_sha256(raw_path),'first':first,'last':last,'intervalCount':max(0,count-1),'total':None if count<2 else delta(first,last),'reportedPositiveEnergyDelta':positive_energy,'maximumSampleGapSeconds':max_gap,'maximumClockDivergenceSeconds':max_divergence,'maximumSleepGapSeconds':max_sleep,'maximumCPUPercentOfOneCore':max_cpu,'samplerExitCode':child.returncode,'samplerCPUSeconds':usage.ru_utime+usage.ru_stime,'samplerMaximumRSSBytes':usage.ru_maxrss*(1 if sys.platform=='darwin' else 1024),'observerAwakeSeconds':time.monotonic()-begin,'observerWallSeconds':time.time()-wall,'scope':'Explicit-PID Recount CPU accounting and memory/IO counters. CPU time uses recorded Mach timebase. Energy is a kernel CPU estimate at context switches, excluding GPU/ANE/device/battery and other processes. Zero alone does not establish support.'}
        with private_output(output,'w') as stream:json.dump(report,stream,indent=2,allow_nan=False);stream.write('\n')
        return report
    except BaseException as error:
        if child is not None:_reap(child)
        try:
            with private_output(failure_path,'w') as stream:json.dump({'state':'failed','type':type(error).__name__,'error':str(error),'acceptedSamples':count,'samplerReaped':child is None or child.returncode is not None,'targetWasNotSignalled':True},stream,indent=2);stream.write('\n')
        except OSError:pass
        raise
    finally:
        if child is not None:
            _reap(child)
            if child.stdout is not None:child.stdout.close()

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--sampler',type=Path,required=True);p.add_argument('--sha256',required=True);p.add_argument('--pid',type=int,required=True);p.add_argument('--samples',type=int,default=10);p.add_argument('--interval-ms',type=int,default=1000);p.add_argument('--max-flavor',type=int,choices=[4,6],default=6);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
    if sys.platform!='darwin':p.error('Native resource sampler requires macOS')
    value=observe(a.sampler,a.pid,a.output,samples=a.samples,interval_ms=a.interval_ms,expected_sha256=a.sha256,max_flavor=a.max_flavor)
    print(json.dumps({'samples':a.samples,'reportedPositiveCPUEnergyDelta':value['reportedPositiveEnergyDelta'],'scope':value['scope']}))
