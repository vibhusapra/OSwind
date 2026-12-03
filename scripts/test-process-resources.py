#!/usr/bin/env python3
"""Offline resource-clock, identity, bounds and owned-child cleanup contracts."""
import copy
import errno
import hashlib
import json
import os
from pathlib import Path
import sys
import subprocess
import tempfile
import threading
import unittest
from unittest import mock
import process_resources as resources

def row(index=0,pid=123,flavor=6):
    value=dict(version=1,type='snapshot',pid=pid,index=index,flavor=flavor,timebaseNumerator=125,timebaseDenominator=3,imageUUID='a'*32)
    value.update({key:'0' for key in resources.COUNTERS})
    value.update(wallNS=str(1700000000000000000+index*1000000000),continuousTicks=str(24000000000000+index*24000000),uptimeTicks=str(23000000000000+index*24000000),processStartTicks='42',userTicks=str(index*72000000),physicalFootprintBytes='1024',residentBytes='2048')
    value.update({key:None if flavor==4 else str(index*2000000000) for key in resources.ENERGY})
    return value

class Contracts(unittest.TestCase):
    def setUp(self):self.directory=tempfile.TemporaryDirectory();self.root=Path(self.directory.name)
    def tearDown(self):self.directory.cleanup()
    def executable(self,body):
        p=self.root/'owned-sampler';p.write_text('#!'+sys.executable+'\nimport json,os,sys,time\n'+body+'\n');p.chmod(0o700)
        return p,hashlib.sha256(p.read_bytes()).hexdigest()
    def run_fixture(self,values,*,extra='',thread=False):
        pidfile=self.root/'sampler.pid'
        code='open('+repr(str(pidfile))+',"w").write(str(os.getpid()))\n'
        code+='values='+repr(values)+'\nfor value in values: print(json.dumps(value),flush=True)\n'+extra
        p,digest=self.executable(code);output=self.root/'result.json'
        return p,digest,output,pidfile
    def gone(self,pidfile):
        pid=int(pidfile.read_text())
        with self.assertRaises(ProcessLookupError):os.kill(pid,0)
    def test_mach_clock_and_multicore_cpu_are_not_nanoseconds_or_clamped(self):
        before=resources.snapshot(row(),123,0);after=resources.snapshot(row(1),123,1);part=resources.delta(before,after)
        self.assertEqual(part['seconds'],1);self.assertEqual(part['cpuSeconds'],3);self.assertEqual(part['cpuPercentOfOneCore'],300)
        self.assertEqual(part['modeledCPUJoules'],2);self.assertEqual(part['modeledCPUWatts'],2)
        self.assertNotAlmostEqual(72000000/1e9,part['cpuSeconds'])
    def test_uint64_precision_retained_before_subtraction(self):
        before=row();after=row(1);before['userTicks']=str(2**64-1-72000000);after['userTicks']=str(2**64-1)
        self.assertEqual(resources.delta(before,after)['cpuSeconds'],3)
    def test_sleep_and_wall_clock_gaps_are_retained_not_continuous_coverage(self):
        before=row();after=row(1)
        after['continuousTicks']=str(int(before['continuousTicks'])+5*24000000)
        after['wallNS']=str(int(before['wallNS'])+5*1000000000)
        part=resources.delta(before,after)
        self.assertEqual(part['seconds'],5);self.assertEqual(part['awakeSeconds'],1)
        self.assertEqual(part['sleepGapSeconds'],4);self.assertEqual(part['cpuPercentOfOneCore'],60)
        after['wallNS']=str(int(after['wallNS'])+2000000000)
        self.assertEqual(resources.delta(before,after)['clockDivergenceSeconds'],2)
    def test_numeric_coercion_overflow_and_missing_fields_refused(self):
        for bad in [False,1,1.0,'-1','+1','01','NaN','1e3',str(2**64)]:
            x=row();x['userTicks']=bad
            with self.assertRaises(resources.ResourceError):resources.snapshot(x,123,0)
        x=row();del x['cycles']
        with self.assertRaises(resources.ResourceError):resources.snapshot(x,123,0)
    def test_process_identity_flavor_clock_and_counter_resets_refused(self):
        for key,bad in [('pid',124),('processStartTicks','43'),('imageUUID','b'*32),('flavor',4),('timebaseNumerator',1),('timebaseDenominator',1),('continuousTicks','1'),('uptimeTicks','1'),('wallNS','1')]:
            x=row(1);x[key]=bad
            with self.assertRaises(resources.ResourceError):resources.delta(row(),x)
        before=row();before['energyNJ']='9';after=row(1);after['energyNJ']='8'
        with self.assertRaises(resources.ResourceError):resources.delta(before,after)
    def test_unsupported_energy_is_null_and_zero_is_not_positive_support(self):
        part=resources.delta(row(flavor=4),row(1,flavor=4));self.assertIsNone(part['modeledCPUJoules']);self.assertIsNone(part['modeledCPUWatts'])
        for key in resources.ENERGY:
            x=row(flavor=4);x[key]='0'
            with self.assertRaises(resources.ResourceError):resources.snapshot(x,123,0)
        a=row();b=row(1);a['energyNJ']=b['energyNJ']='0';self.assertEqual(resources.delta(a,b)['modeledCPUJoules'],0)
    def test_transport_whitelists_and_writes_private_complete_files(self):
        values=[row(),row(1)];values[0]['futurePrivateField']='must-not-persist'
        p,digest,output,pidfile=self.run_fixture(values);report=resources.observe(p,123,output,samples=2,interval_ms=100,expected_sha256=digest)
        self.assertEqual(report['total']['cpuSeconds'],3);self.assertTrue(report['reportedPositiveEnergyDelta']);self.assertNotIn('futurePrivateField',output.with_suffix('.jsonl').read_text())
        self.assertEqual(output.stat().st_mode&0o777,0o600);self.assertEqual(output.with_suffix('.jsonl').stat().st_mode&0o777,0o600);self.gone(pidfile)
    def test_wrong_hash_existing_output_and_broken_symlink_refuse_before_spawn(self):
        p,digest,output,pidfile=self.run_fixture([row()])
        with self.assertRaises(ValueError):resources.observe(p,123,output,expected_sha256='0'*64)
        self.assertFalse(pidfile.exists());output.symlink_to(self.root/'absent')
        with self.assertRaises(ValueError):resources.observe(p,123,output,expected_sha256=digest)
        self.assertFalse(pidfile.exists())
    def test_malformed_hanging_child_is_reaped_without_signalling_target(self):
        p,digest,output,pidfile=self.run_fixture([row(),{'bad':'record'}],extra='time.sleep(60)')
        with self.assertRaises(resources.ResourceError):resources.observe(p,123,output,samples=2,expected_sha256=digest)
        self.gone(pidfile);failure=json.loads(output.with_suffix('.failure.json').read_text());self.assertTrue(failure['samplerReaped']);self.assertTrue(failure['targetWasNotSignalled']);self.assertFalse(output.exists())
    def test_partial_extra_and_failed_exit_cannot_qualify(self):
        for number,extra in enumerate(['print("partial",end="",flush=True)','print(json.dumps(values[0]),flush=True)','sys.exit(2)']):
            with self.subTest(case=number):
                home=self.root/str(number);home.mkdir();old=self.root;self.root=home
                try:
                    p,digest,output,pidfile=self.run_fixture([row()],extra=extra)
                    with self.assertRaises(resources.ResourceError):resources.observe(p,123,output,samples=1,expected_sha256=digest)
                    self.gone(pidfile)
                finally:self.root=old
    def test_stream_byte_limit_reaps_owned_sampler(self):
        p,digest,output,pidfile=self.run_fixture([row()],extra='time.sleep(60)')
        with mock.patch.object(resources,'MAX_BYTES',10):
            with self.assertRaisesRegex(resources.ResourceError,'byte budget'):resources.observe(p,123,output,samples=1,expected_sha256=digest)
        self.gone(pidfile);self.assertFalse(output.exists())
    def test_executable_changed_during_observation_cannot_publish_success(self):
        p,digest,output,pidfile=self.run_fixture([row()],extra='open(sys.argv[0],"a").write("# owned change\\n")')
        with self.assertRaisesRegex(resources.ResourceError,'changed during'):resources.observe(p,123,output,samples=1,expected_sha256=digest)
        self.assertFalse(output.exists());self.gone(pidfile)
    def test_native_error_reason_cannot_persist_arbitrary_fields(self):
        value={'type':'error','reason':['invalid'],'errno':False,'futurePrivateField':'not-persisted'}
        with self.assertRaisesRegex(resources.ResourceError,'invalid_native_error.*None'):resources.snapshot(value,123,0)
    def test_background_thread_failure_still_reaps(self):
        p,digest,output,pidfile=self.run_fixture([{'bad':'record'}],extra='time.sleep(60)');errors=[]
        def operation():
            try:resources.observe(p,123,output,expected_sha256=digest)
            except resources.ResourceError as e:errors.append(e)
        worker=threading.Thread(target=operation);worker.start();worker.join(5);self.assertFalse(worker.is_alive());self.assertEqual(len(errors),1);self.gone(pidfile)
    def test_observer_failure_leaves_an_actual_owned_target_alive(self):
        target=subprocess.Popen([sys.executable,'-c','import time;time.sleep(60)'],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        try:
            p,digest,output,pidfile=self.run_fixture([row(pid=target.pid),{'bad':'record'}],extra='time.sleep(60)')
            with self.assertRaises(resources.ResourceError):resources.observe(p,target.pid,output,samples=2,expected_sha256=digest)
            self.assertIsNone(target.poll());self.gone(pidfile)
        finally:target.terminate();target.wait(timeout=5)
    def test_enospc_diagnostic_failure_cannot_prevent_sampler_cleanup(self):
        p,digest,output,pidfile=self.run_fixture([row()],extra='time.sleep(60)');original=os.fdopen
        class Broken:
            def __init__(self,fd):self.stream=original(fd,'wb')
            def __enter__(self):return self
            def __exit__(self,*args):self.stream.close()
            def write(self,*args):raise OSError(errno.ENOSPC,'owned no-space injection')
        def open_file(fd,mode):
            if mode=='wb':return Broken(fd)
            raise OSError(errno.ENOSPC,'owned diagnostic no-space injection')
        with mock.patch.object(resources.os,'fdopen',side_effect=open_file):
            with self.assertRaises(OSError):resources.observe(p,123,output,expected_sha256=digest)
        self.gone(pidfile)

if __name__=='__main__':unittest.main()
