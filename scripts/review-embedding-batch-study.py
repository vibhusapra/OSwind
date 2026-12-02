#!/usr/bin/env python3
from pathlib import Path
import json,gzip,hashlib,math,statistics,sys,argparse
parser=argparse.ArgumentParser(description='Verify all raw embedding batch vectors and timing arithmetic without requests.');parser.add_argument('--root',type=Path,required=True);parser.add_argument('--corpus',type=Path,required=True);args=parser.parse_args();root=args.root.resolve()
load=lambda p:json.loads(p.read_text())
plan=load(root/'protocol.json');result=load(root/'result.json')
assert hashlib.sha256((root/'run.py').read_bytes()).hexdigest()==plan['driverSHA256']
assert plan['sequence']==[16,32,32,16,32,16,16,32] and plan['inputs']==512
source=args.corpus.resolve();assert hashlib.sha256(source.read_bytes()).hexdigest()==plan['sourceSHA256']
corpus=load(source)[:512]
assert [v['id'] for v in corpus]==plan['ids']
texts=['\n'.join([v['title'],v['app'],v.get('url') or '',v['text']])[:12000] for v in corpus]
assert hashlib.sha256(json.dumps(texts,ensure_ascii=False,separators=(',',':')).encode()).hexdigest()==plan['inputSHA256']
runs=[];baseline=None;minimumCosine=1.;maximumDelta=0.;checked=0
for i,budget in enumerate(plan['sequence']):
    row=load(root/f'run-{i}.json');assert row['run']==i and row['batchSize']==budget
    file=root/row['vectorsFile'];assert hashlib.sha256(file.read_bytes()).hexdigest()==row['vectorsSHA256']
    with gzip.open(file,'rt') as f:vectors=json.load(f)
    assert len(vectors)==512
    if baseline is None:baseline=vectors
    for original,current in zip(baseline,vectors):
        assert len(current)==1024 and all(math.isfinite(x) for x in current)
        norm=math.fsum(x*x for x in current);baseNorm=math.fsum(x*x for x in original)
        assert norm>0 and baseNorm>0
        cosine=math.fsum(a*b for a,b in zip(original,current))/math.sqrt(norm*baseNorm)
        minimumCosine=min(minimumCosine,cosine)
        maximumDelta=max(maximumDelta,max(abs(a-b) for a,b in zip(original,current)))
        checked+=1
    events=row['events'];assert [e['offset'] for e in events]==list(range(0,512,budget))
    assert all(e['size']==budget and e['seconds']>=e['embedSeconds']>=0 for e in events)
    assert math.fsum(e['seconds'] for e in events)<=row['seconds']
    runs.append({'run':i,'batchSize':budget,'seconds':row['seconds']})
assert result['runs']==runs
medians={str(b):statistics.median(v['seconds'] for v in runs if v['batchSize']==b) for b in [16,32]}
assert medians==result['medianSeconds']
blocks=[]
for start in [0,4]:
    values=runs[start:start+4]
    blocks.append({str(b):statistics.median(v['seconds'] for v in values if v['batchSize']==b) for b in [16,32]})
for name in ['runtime-before.json','runtime-after.json']:
    runtime=load(root/name);model=next(v for v in runtime['tags']['models'] if v['name']==plan['model'])
    assert model['digest']==plan['digest'] and not model.get('remote_host') and not model.get('remote_model')
assert load(root/'runtime-before.json')['version']==load(root/'runtime-after.json')['version']
output={'state':'independently-reviewed-exploratory-batches','runs':runs,'medianSeconds':medians,'fourRunBlockMedians':blocks,'vectorsChecked':checked,'dimensions':1024,'minimumCosineVersusFirstTrial':minimumCosine,'maximumAbsoluteCoordinateDelta':maximumDelta,'numericalGatePass':minimumCosine>=.99999 and maximumDelta<=.001,'timingGatePass':all(v['32']<v['16'] for v in blocks),'productDecision':'Keep original source batch budget; timing direction is inconsistent between counterbalanced blocks. No performance improvement established.','limits':plan['limits']}
print(json.dumps(output,indent=2,allow_nan=False))
