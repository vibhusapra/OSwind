#!/usr/bin/env python3
"""Recompute retained live-audio preparation evidence; no network or model access."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re

RUNTIME='13db1382f9917fcbb67ceb64324f0bd6f1ca9614'
QUALIFIED='cb7ad1339b9455a004e2a93804475cb2e903f872'
METHODS={
    'testActualParentPreparationLeavesMainActorResponsiveAndFinishSavesExactClip',
    'testCancelledDrainStillJoinsBlockedEmbeddingBeforeReleasingClipAndStore',
    'testFreshLockSecureExclusionAndIdentityChecksRefusePreparedSource',
    'testChangedPrivacyCancelsPreparationBeforeCopyOrInsert',
    'testSearchOrRetentionDriftDropsOldPreparationButNextQueuedChunkUsesCurrentSettings',
    'testIndependentAnswerProviderChangeKeepsCurrentPreparedSource',
}

def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def read(path):return json.loads(path.read_text())
def methods(text):return re.findall(r"Test Case '-\[([^\]]+)\]' (passed|skipped|failed) \(",text)

def review(root):
    manifest=read(root/'MANIFEST.json')
    for name,row in manifest.items():
        relative=Path(name)
        assert not relative.is_absolute() and '..' not in relative.parts
        p=root/relative
        assert p.is_file() and p.stat().st_size==row['bytes'] and sha(p)==row['sha256'],name
    summary=[];native_cases=0;vectors=0;models=set()
    for mode in ['debug-final','full-debug','optimized','tsan']:
        home=root/mode;result=read(home/'result.json');log=(home/'test.log').read_text();actual=methods(log)
        counts={v:sum(s==v for _,s in actual) for v in ['passed','skipped','failed']}
        assert result['qualified'] and result['exitCode']==0 and result['sourceUnchanged']
        assert result['sourceCommit']==QUALIFIED and result['logSHA256']==sha(home/'test.log')
        assert counts==result['counts'] and [list(x) for x in actual]==result['methods']
        assert result['threadSanitizerReports']==log.count('WARNING: ThreadSanitizer')==0
        new={n.split(' ',1)[1]:s for n,s in actual if n.startswith('OSwindCoreTests.LiveAudioPreparationTests ')}
        assert set(new)==METHODS and set(new.values())=={'passed'}
        if mode=='full-debug':assert counts=={'passed':3039,'skipped':215,'failed':0}
        else:
            assert counts=={'passed':205,'skipped':3,'failed':0}
            cases=read(home/'observations/result.json')['cases']
            kinds={'note','long-note','recap','audio-import','live-audio','clipboard','tool','sample'}
            assert len(cases)==16 and {(c['kind'],c['provider']) for c in cases}=={(k,p) for k in kinds for p in ['apple','ollama']}
            for number,c in enumerate(cases,1):
                assert c==read(home/'observations'/f'case-{number:02d}.json')
                apple=c['provider']=='apple';dimension=512 if apple else 1024
                assert type(c['dimension']) is int and type(c['appleLoads']) is int
                assert c['dimension']==dimension and c['appleLoads']==(1 if apple else 0)
                if apple:assert c['modelID']=='apple-nl-sentence-en-v1'
                else:
                    assert c['modelID'].startswith('ollama:qwen3-embedding:0.6b@');models.add(c['modelID'])
                sources={m['id'] for m in c['sources']};assert len(sources)==(6 if c['kind']=='sample' else 1)
                assert {v['sourceID'] for v in c['vectors']}==sources
                for vector in c['vectors']:
                    assert vector['modelID']==c['modelID'] and vector['dimension']==dimension and len(vector['vector'])==dimension
                    assert all(math.isfinite(v) for v in vector['vector']) and math.isclose(math.fsum(v*v for v in vector['vector']),1,abs_tol=1e-4)
                    vectors+=1
                found=c['retrieval'];assert found['modelID']==c['modelID'] and found['warnings']==[]
                assert any(h['memory']['id'] in sources for h in found['hits'])
                if c['kind']=='recap':assert [s['id'] for s in c['sources'][0]['recap']['sources']]==['owned-parent']
                if c['kind'] in ['audio-import','live-audio']:assert c['sources'][0]['audioPath'] and c['sources'][0]['transcript']
                native_cases+=1
        summary.append({'mode':mode,'counts':counts})
    assert len(models)==1
    baseline=read(root/'baseline/result.json');baseline_log=(root/'baseline/test.log').read_text();rows=methods(baseline_log)
    assert baseline['exitCode']!=0 and len(rows)==1 and rows[0][1]=='failed'
    assert 'Live parent preparation blocked the main actor' in baseline_log
    pii=read(root/'native-pii/result.json');pii_log=(root/'native-pii/test.log').read_text();pii_rows=methods(pii_log)
    assert pii['exitCode']==0 and pii['counts']=={'passed':3,'skipped':0,'failed':0}
    assert len(pii_rows)==3 and all(s=='passed' for _,s in pii_rows)
    assert [list(x) for x in pii_rows]==pii['methods'] and pii['logSHA256']==sha(root/'native-pii/test.log')
    assert pii['frozenDebugUnchanged']
    package=read(root/'package/result.json')
    assert package['sourceCommit']==RUNTIME and package['qualifiedSourceHead']==QUALIFIED
    assert package['state']=='qualified-development-package' and package['allAppFilesVerified']==len(package['appFiles'])==34
    assert all(v['matchesOwnCanonicalText'] for v in package['executables'].values())
    assert package['allFrozenEnginesSourceInputsAndPriorAppUnchanged']
    assert len(package['smoke'])==3 and all(p['exitCode']==0 for p in package['smoke'])
    hits=read(root/'package/search.stdout');assert len(hits)==1 and hits[0]['memory']['text']=='Authored audiopreparationpolicysmokesentinel for the packaged app.'
    return {'retainedFilesVerified':len(manifest),'modes':summary,'authoredNativeCases':native_cases,'parentVectorRows':vectors,'modelID':next(iter(models)),'normalAppFiles':34,'nativePIISupplement':pii['counts'],'scope':'Retained log/count/vector/source/owned-clip assertions and package receipt. Known PII email miss remains a limitation. Not archive authentication, independent binary execution, speech/device quality, measured speed/energy or full-v0 qualification.'}

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('root',type=Path);args=parser.parse_args()
    print(json.dumps(review(args.root),indent=2))
