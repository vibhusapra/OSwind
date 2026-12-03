#!/usr/bin/env python3
"""Offline inspection of the retained inactivity-policy qualification."""
import argparse
import hashlib
import json
from pathlib import Path
import re

RUNTIME='3fbb266817e6a7824dfdbb6c527e167d9db1b763'
QUALIFIED='04e2ff9987902133abb07ed7772738f1dba02233'
def read(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def methods(text):return re.findall(r"Test Case '-\[([^\]]+)\]' (passed|skipped|failed) \(",text)

def review(root):
    manifest=read(root/'MANIFEST.json')
    for name,meta in manifest.items():
        path=Path(name);assert not path.is_absolute() and '..' not in path.parts
        p=root/path;assert p.is_file() and p.stat().st_size==meta['bytes'] and sha(p)==meta['sha256'],name
    modes=[];native=0;models=set();images=0
    for mode in ['debug-final','full-debug','optimized','tsan']:
        home=root/mode;result=read(home/'result.json');text=(home/'test.log').read_text();actual=methods(text)
        counts={v:sum(s==v for n,s in actual) for v in ['passed','skipped','failed']}
        assert result['sourceCommit']==QUALIFIED and result['qualified'] and result['sourceUnchanged'] and result['exitCode']==0
        assert result['logSHA256']==sha(home/'test.log') and result['methods']==[list(x) for x in actual] and result['counts']==counts
        assert result['threadSanitizerReports']==text.count('WARNING: ThreadSanitizer')==0
        if mode=='full-debug':
            assert counts=={'passed':3061,'skipped':218,'failed':0}
            assert ('OSwindAppTests.WorkspaceWakeLifecycleTests testQuietPowerAndSessionCallbacksDoNotRequestVisualCatchup','skipped') in actual
            assert 'Visual admission requires an unlocked session and allowed thermal state' in text
        else:
            assert counts=={'passed':170,'skipped':0,'failed':0}
            new=[(n,s) for n,s in actual if any(label in n for label in ['CaptureInactivityPolicyTests ','CaptureInactivityControllerTests ','CaptureInactivitySetupTests ','ReplayInactivityTests '])]
            assert len(new)==24 and all(s=='passed' for n,s in new)
            cases=read(home/'inactive-observations/result.json')['cases']
            assert len(cases)==4 and {(c['mode'],c['provider']) for c in cases}=={(m,p) for m in ['snapshot','accessibility'] for p in ['apple','ollama']}
            for number,c in enumerate(cases,1):
                assert c==read(home/'inactive-observations'/f'case-{number:02d}.json')
                for key in ['dimension','appleLoads','reads','pixels','saved','unchanged','idleDeferrals']:assert type(c[key]) is int
                apple=c['provider']=='apple';ax=c['mode']=='accessibility'
                assert c['dimension']==(512 if apple else 1024) and c['appleLoads']==(1 if apple else 0)
                if apple:assert c['modelID']=='apple-nl-sentence-en-v1'
                else:assert c['modelID'].startswith('ollama:qwen3-embedding:0.6b@');models.add(c['modelID'])
                assert c['saved']==c['unchanged']==1 and c['idleDeferrals']==20
                assert c['pixels']==(0 if ax else 2) and c['reads']==(4 if ax else 9)
                source=c['source'];assert 'cobalt orchid' in source['text']
                if ax:
                    assert source['textObservation']['samples']==2 and source['textObservation']['largestGapSeconds']==30
                    assert not source.get('imagePath') and source['endTimestamp']>source['timestamp']
                else:assert source['imagePath'] and not source.get('textObservation')
                found=c['retrieval'];assert found['modelID']==c['modelID'] and found['warnings']==[]
                assert [hit['memory']['id'] for hit in found['hits']]==[source['id']]
                native+=1
            selected=read(home/'selected-observations/result.json')['cases']
            assert len(selected)==12 and {(c['mode'],c['initialProvider'],c['variant']) for c in selected}=={(m,p,v) for m in ['snapshot','accessibility'] for p in ['apple','ollama'] for v in ['short','long','switch']}
            for number,c in enumerate(selected,1):
                assert c==read(home/'selected-observations'/f'case-{number:02d}.json')
                chosen=('ollama' if c['initialProvider']=='apple' else 'apple') if c['variant']=='switch' else c['initialProvider']
                assert c['selectedProvider']==chosen and c['dimension']==(512 if chosen=='apple' else 1024)
                assert c['appleLoads']==int(c['initialProvider']=='apple' or chosen=='apple')
                assert c['refusedTextSettingsChange']==(c['mode']=='accessibility' and c['variant']=='switch')
                assert bool(c['source']['imagePath'])==(c['mode']=='snapshot')
                assert re.fullmatch('[0-9a-f]{64}',c['source']['contentHash'])
                native+=1
            assert len(list((home/'ui').glob('*.png')))==8;images+=8
        modes.append({'mode':mode,'counts':counts})
    assert len(models)==1
    control=read(root/'controlled-regressions/result.json');actual=methods((root/'controlled-regressions/test.log').read_text())
    assert control['exitCode']!=0 and len(actual)==3 and all(s=='failed' for n,s in actual)
    assert control['methods']==[list(x) for x in actual]
    package=read(root/'package/result.json')
    assert package['sourceCommit']==RUNTIME and package['qualifiedSourceHead']==QUALIFIED and package['state']=='qualified-development-package'
    assert package['allAppFilesVerified']==len(package['appFiles'])==34 and package['allFrozenEnginesSourceInputsAndPriorAppUnchanged']
    assert all(v['matchesOwnCanonicalText'] for v in package['executables'].values())
    assert len(package['smoke'])==3
    for entry in package['smoke']:
        assert entry['exitCode']==0
        for stream in ['stdout','stderr']:assert entry[stream+'SHA256']==sha(root/'package'/(entry['label']+'.'+stream))
    hits=read(root/'package/search.stdout');assert len(hits)==1 and hits[0]['memory']['text']=='Authored inactivitypolicysmokesentinel for the packaged app.'
    return {'filesVerified':len(manifest),'modes':modes,'nativeCaseExecutions':native,'settingsRasters':images,'qwenModelID':next(iter(models)),'normalAppFiles':34,'scope':'Recomputed logs, declared case identities, model/cadence/source/retrieval facts and package receipt. Authored context/clock/pixel controls; not archive authentication, physical capture, natural cadence, sustained power, relevance quality or full-v0 acceptance.'}

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('root',type=Path);a=p.parse_args();print(json.dumps(review(a.root),indent=2))
