#!/usr/bin/env python3
"""Reinspect retained snapshot-duplicate logs, authored images and package receipts."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import struct
import zlib

SOURCE='11d1d30d449762d8f6ad5aeba90288fdffd75b76'
def read(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def methods(text):return re.findall(r"Test Case '-\[([^\]]+)\]' (passed|skipped|failed) \(",text)
def png(path,width,height):
    data=path.read_bytes();assert data[:8]==b'\x89PNG\r\n\x1a\n' and len(data)<20*1024*1024
    offset=8;first=True;ended=False
    while offset<len(data):
        assert offset+12<=len(data);length=struct.unpack_from('>I',data,offset)[0];kind=data[offset+4:offset+8];payload=data[offset+8:offset+8+length]
        assert len(payload)==length and offset+12+length<=len(data)
        assert zlib.crc32(kind+payload)&0xffffffff==struct.unpack_from('>I',data,offset+8+length)[0]
        if first:assert kind==b'IHDR' and struct.unpack_from('>II',payload)==(width,height);first=False
        offset+=length+12
        if kind==b'IEND':ended=True;break
    assert ended and offset==len(data)
def review(root):
    manifest=read(root/'MANIFEST.json');files={str(p.relative_to(root)) for p in root.rglob('*') if p.is_file() and p.name!='MANIFEST.json'}
    assert set(manifest)==files
    for name,meta in manifest.items():
        relative=Path(name);assert not relative.is_absolute() and '..' not in relative.parts
        p=root/relative;assert not p.is_symlink() and p.stat().st_size==meta['bytes'] and sha(p)==meta['sha256'],name
    outputs=[];native=0
    for mode in ['debug-final','full-debug','optimized','tsan']:
        home=root/mode;result=read(home/'result.json');log=(home/'test.log').read_text();actual=methods(log)
        counts={v:sum(s==v for _,s in actual) for v in ['passed','skipped','failed']}
        assert result['sourceCommit']==SOURCE and result['sourceUnchanged'] and result['qualified'] and result['exitCode']==0
        assert counts==result['counts'] and [list(x) for x in actual]==result['methods'] and result['logSHA256']==sha(home/'test.log')
        assert counts['failed']==0 and result['threadSanitizerReports']==log.count('WARNING: ThreadSanitizer')==0
        new=[(n,s) for n,s in actual if 'SnapshotDuplicate' in n];assert len(new)==18
        if mode=='full-debug':
            assert len(actual)==3297
            assert sum(s=='passed' for _,s in new)==17 and sum(s=='skipped' for _,s in new)==1
        else:
            assert counts=={'passed':220,'skipped':8,'failed':0} and all(s=='passed' for _,s in new)
            result=read(home/'native/result.json');assert result['saved']==2 and result['unchanged']==1 and 0<result['formerGlobalDifference']<2
            sources=read(home/'native/sources.json');assert len(sources)==2 and len({s['id'] for s in sources})==2
            for source,word in zip(sources,['tuesday','friday']):
                assert word in source['text'].lower() and not source.get('imagePath') and source['display']=='owned-window'
                png(home/'native'/(word+'.png'),1280,720)
            work=read(home/'work.json');assert len(work)==2 and {(r['width'],r['height']) for r in work}=={(1440,900),(2560,1440)}
            for row in work:
                assert all(type(v) in [int,float] and math.isfinite(v) and v>=0 for v in row.values())
                assert row['sourceRGB']==1 and row['samples']==12 and row['scratchBytes']==row['width']*row['height']*4 and row['legacyEditDifference']<2
                assert row['exactP95MS']>=row['exactMedianMS'] and row['legacyP95MS']>=row['legacyMedianMS']
            for kind,count in [('selected-observations',12),('inactive-observations',4)]:
                cases=read(home/kind/'result.json')['cases'];assert len(cases)==count
                if count==12:assert {(c['mode'],c['initialProvider'],c['variant']) for c in cases}=={(m,p,v) for m in ['snapshot','accessibility'] for p in ['apple','ollama'] for v in ['short','long','switch']}
                else:assert {(c['mode'],c['provider']) for c in cases}=={(m,p) for m in ['snapshot','accessibility'] for p in ['apple','ollama']}
                for i,c in enumerate(cases,1):
                    assert c==read(home/kind/f'case-{i:02d}.json')
                    chosen=c['selectedProvider'] if count==12 else c['provider']
                    assert type(c['dimension']) is int and type(c['appleLoads']) is int
                    assert c['dimension']==(512 if chosen=='apple' else 1024)
                    assert (c['modelID']=='apple-nl-sentence-en-v1') if chosen=='apple' else c['modelID'].startswith('ollama:qwen3-embedding:0.6b@')
                    if count==12:
                        expected=('ollama' if c['initialProvider']=='apple' else 'apple') if c['variant']=='switch' else c['initialProvider']
                        assert chosen==expected and c['appleLoads']==int(c['initialProvider']=='apple' or chosen=='apple')
                        assert re.fullmatch('[0-9a-f]{64}',c['source']['contentHash'])
                        assert c['refusedTextSettingsChange']==(c['mode']=='accessibility' and c['variant']=='switch')
                        assert bool(c['source']['imagePath'])==(c['mode']=='snapshot')
                    else:
                        assert c['retrieval']['modelID']==c['modelID'] and c['retrieval']['warnings']==[]
                        assert [h['memory']['id'] for h in c['retrieval']['hits']]==[c['source']['id']]
                        for field in ['saved','unchanged','idleDeferrals','pixels','reads']:assert type(c[field]) is int
                        assert c['saved']==c['unchanged']==1 and c['idleDeferrals']==20
                        ax=c['mode']=='accessibility';assert c['pixels']==(0 if ax else 2) and c['reads']==(4 if ax else 9)
                        if ax:assert c['source']['textObservation']['samples']==2 and c['source']['textObservation']['largestGapSeconds']==30
                    native+=1
            assert len(list((home/'ui').glob('*.png')))==8
        outputs.append({'mode':mode,'counts':counts})
    control=read(root/'controlled-legacy/result.json');actual=methods((root/'controlled-legacy/test.log').read_text())
    assert control['exitCode']!=0 and len(actual)==4 and all(s=='failed' for _,s in actual) and control['methods']==[list(x) for x in actual]
    assert control['candidateSHA256']==sha(root/'controlled-legacy/candidate.swift') and control['faultSHA256']==sha(root/'controlled-legacy/fault.swift')
    for label in ['controlled-final-fence','controlled-source-rgb']:
        home=root/label;control=read(home/'result.json');actual=methods((home/'test.log').read_text())
        assert control['exitCode']!=0 and len(actual)==1 and actual[0][1]=='failed' and control['methods']==[list(x) for x in actual]
        assert control['candidateSHA256']==sha(home/'candidate.swift') and control['faultSHA256']==sha(home/'fault.swift')
        target='Capture.swift' if label=='controlled-final-fence' else 'SnapshotDuplicates.swift'
        assert control['candidateSHA256']==sha(root/'source/Sources/OSwindCore'/target)
    package=read(root/'package/result.json');assert package['sourceCommit']==package['qualifiedSourceHead']==SOURCE and package['state']=='qualified-development-package'
    assert package['allAppFilesVerified']==len(package['appFiles'])==34 and package['allFrozenEnginesSourceInputsAndPriorAppUnchanged']
    assert all(v['matchesOwnCanonicalText'] for v in package['executables'].values()) and len(package['smoke'])==3
    for row in package['smoke']:
        assert row['exitCode']==0
        for stream in ['stdout','stderr']:assert row[stream+'SHA256']==sha(root/'package'/(row['label']+'.'+stream))
    signing=read(root/'package/development-signing.json');assert signing==package['signing']
    assert signing['kind']=='Apple Development' and signing['notarized'] is False and signing['timestampRequested'] is False
    assert signing['noExplicitRequirementOverride'] and signing['priorRuntimeDevelopmentRequirementMatched']
    assert all(step['exitCode']==0 for step in signing['steps'])
    hits=read(root/'package/search.stdout');assert len(hits)==1 and hits[0]['memory']['text']=='Authored snapshotduplicatesmokesentinel for the packaged app.'
    return {'filesVerified':len(manifest),'modes':outputs,'selectedModelCaseExecutions':native,'nativeVisionPairs':3,'settingsRasters':24,'normalAppFiles':34,'scope':'Recomputed retained logs, native authored PNG structure/CRC and words, declared model cases and package receipts. Not binary execution, archive authentication, natural capture, energy, ranking or full-v0 acceptance.'}
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('root',type=Path);args=parser.parse_args();print(json.dumps(review(args.root),indent=2))
