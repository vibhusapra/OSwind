#!/usr/bin/env python3
"""Owned native sampler contracts; no capture, history or privileged access."""
import argparse
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import time
import process_resources as resources

def read(child):
    if not select.select([child.stdout],[],[],8)[0]:raise RuntimeError('Owned sampler timed out')
    line=child.stdout.readline(16385)
    if not line.endswith(b'\n'):raise RuntimeError('Owned sampler line missing or too long')
    return json.loads(line)

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--sampler',required=True,type=Path);p.add_argument('--sha256',required=True);p.add_argument('--output',required=True,type=Path);a=p.parse_args()
    if sys.platform!='darwin':p.error('Native contracts require macOS')
    binary=a.sampler.resolve();assert resources.file_sha256(binary)==a.sha256
    root=a.output.resolve();root.mkdir(mode=0o700,exist_ok=False)
    env={k:os.environ[k] for k in ['PATH','HOME','TMPDIR','LANG','__CF_USER_TEXT_ENCODING'] if k in os.environ}
    target=subprocess.Popen([sys.executable,'-c','import sys;print("ready",flush=True);sys.stdin.buffer.read()'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=env,bufsize=0)
    sampler=None;resumed=False;cases=[]
    try:
        if not select.select([target.stdout],[],[],8)[0] or target.stdout.readline(64)!=b'ready\n':raise RuntimeError('Owned Python target not ready')
        # Explicitly pause only our sampler, never the target. It must resume
        # with a real clock gap and a full next interval, not a catch-up burst.
        sampler=subprocess.Popen([str(binary),'--pid',str(target.pid),'--samples','3','--interval-ms','100'],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,env=env,bufsize=0)
        first=resources.snapshot(read(sampler),target.pid,0)
        os.kill(sampler.pid,signal.SIGSTOP);time.sleep(.35);os.kill(sampler.pid,signal.SIGCONT);resumed=True
        second=resources.snapshot(read(sampler),target.pid,1);third=resources.snapshot(read(sampler),target.pid,2)
        assert sampler.wait(timeout=5)==0
        gap=resources.delta(first,second);next_gap=resources.delta(second,third)
        assert gap['seconds']>=.3 and next_gap['seconds']>=.08
        assert target.poll() is None
        (root/'delayed-sampler.jsonl').write_text(''.join(json.dumps(r,sort_keys=True)+'\n' for r in [first,second,third]))
        cases.append({'name':'delayed-sampler-resumes-without-catchup','gap':gap,'nextGap':next_gap,'targetRemainedLive':True})
        fallback=resources.observe(binary,target.pid,root/'fallback.json',samples=2,interval_ms=100,expected_sha256=a.sha256,max_flavor=4)
        assert fallback['first']['flavor']==4 and fallback['total']['modeledCPUJoules'] is None
        cases.append({'name':'native-flavor4-keeps-energy-null','passed':True})
        for args in [['--pid','0'],['--pid',str(target.pid),'--pid',str(target.pid)],['--pid',str(target.pid),'--samples','86402'],['--pid',str(target.pid),'--samples','86401','--interval-ms','10000']]:
            r=subprocess.run([str(binary),*args],env=env,capture_output=True,timeout=5);assert r.returncode==64 and not r.stdout
        cases.append({'name':'native-argument-refusals','passed':4})
        # Reap the child before querying its old PID. The helper must not
        # invent a final sample for a process that no longer exists.
        target.stdin.close();assert target.wait(timeout=5)==0
        r=subprocess.run([str(binary),'--pid',str(target.pid)],env=env,capture_output=True,timeout=5)
        assert r.returncode!=0;assert json.loads(r.stdout)['reason']=='resource_read_failed'
        cases.append({'name':'exited-owned-pid-refused','passed':True})
        assert resources.file_sha256(binary)==a.sha256
        (root/'result.json').write_text(json.dumps({'passed':True,'samplerSHA256':a.sha256,'cases':cases,'scope':'Owned process API/scheduling contracts only; no power, capture or performance qualification'},indent=2)+'\n')
        print(json.dumps({'passed':True,'cases':len(cases)}))
    finally:
        if sampler is not None:
            if not resumed and sampler.poll() is None:
                try:os.kill(sampler.pid,signal.SIGCONT)
                except ProcessLookupError:pass
            resources._reap(sampler);sampler.stdout.close()
        resources._reap(target)
        if not target.stdin.closed:target.stdin.close()
        target.stdout.close()

if __name__=='__main__':main()
