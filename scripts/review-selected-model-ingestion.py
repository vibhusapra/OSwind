#!/usr/bin/env python3
"""Inspect retained local-model ingestion logs, vectors and CLI observations."""
import argparse,hashlib,json,math,re
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('root',type=Path);root=p.parse_args().root
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
manifest=json.loads((root/'MANIFEST.json').read_text())
for name,row in manifest.items():
 q=Path(name);assert not q.is_absolute() and '..' not in q.parts
 assert (root/q).is_file() and (root/q).stat().st_size==row['bytes'] and sha(root/q)==row['sha256'],name
summary=[];models=set();native_cases=0;vectors=0
kinds={'note','long-note','recap','audio-import','live-audio','clipboard','tool','sample'}
for mode in ['debug-final','full-debug','optimized','tsan']:
 result=json.loads((root/mode/'result.json').read_text());log=(root/mode/'test.log').read_text()
 rows=re.findall(r"Test Case '-\[([^\]]+)\]' (passed|skipped|failed) \(",log)
 counts={state:sum(s==state for _,s in rows) for state in ['passed','skipped','failed']}
 assert [list(v) for v in rows]==result['methods'] and counts==result['counts']
 assert result['qualified'] and result['exitCode']==0 and result['sourceUnchanged'] and counts['failed']==0
 assert result['sourceCommit']=='0629963cd73bea90ad6f28eea570ea8da41c9aef'
 assert result['logSHA256']==sha(root/mode/'test.log') and result['threadSanitizerReports']==log.count('WARNING: ThreadSanitizer')==0
 if mode=='full-debug':assert len(rows)==3248
 else:
  assert counts=={'passed':199,'skipped':3,'failed':0}
  data=json.loads((root/mode/'observations/result.json').read_text())['cases'];assert len(data)==16
  assert {(v['kind'],v['provider']) for v in data}=={(k,p) for k in kinds for p in ['apple','ollama']}
  for i,row in enumerate(data,1):
   assert row==json.loads((root/mode/'observations'/f'case-{i:02d}.json').read_text())
   dim=512 if row['provider']=='apple' else 1024;assert row['dimension']==dim and row['appleLoads']==(1 if dim==512 else 0)
   if dim==512:assert row['modelID']=='apple-nl-sentence-en-v1'
   else:assert row['modelID'].startswith('ollama:qwen3-embedding:0.6b@');models.add(row['modelID'])
   ids={m['id'] for m in row['sources']};assert len(ids)==(6 if row['kind']=='sample' else 1)
   assert {v['sourceID'] for v in row['vectors']}==ids
   for v in row['vectors']:
    assert v['modelID']==row['modelID'] and v['dimension']==dim and len(v['vector'])==dim
    assert all(math.isfinite(x) for x in v['vector']) and math.isclose(math.fsum(x*x for x in v['vector']),1,abs_tol=1e-4)
    vectors+=1
   found=row['retrieval'];assert found['modelID']==row['modelID'] and found['warnings']==[]
   assert any(hit['memory']['id'] in ids for hit in found['hits'])
   if row['kind']=='recap':assert [v['id'] for v in row['sources'][0]['recap']['sources']]==['owned-parent']
   if row['kind'] in ['audio-import','live-audio']:assert row['sources'][0]['audioPath'] and row['sources'][0]['transcript']
   native_cases+=1
 summary.append({'mode':mode,'counts':counts})
assert len(models)==1
qwen=next(iter(models))
for folder,process_count,case_count in [('cli-pairs',46,4),('normal-cli',23,2)]:
 cli=json.loads((root/folder/'result.json').read_text());assert len(cli['processes'])==process_count and len(cli['cases'])==case_count
 for process in cli['processes']:
  label=process['label'];assert process['exitCode']==0
  assert process['stdoutSHA256']==sha(root/folder/(label+'.stdout')) and process['stderrSHA256']==sha(root/folder/(label+'.stderr'))
 for row in cli['cases']:
  label=row['provider']+'-'+row['phase'];initial=json.loads((root/folder/(label+'-before-index.json')).read_text());final=json.loads((root/folder/(label+'-after-index.json')).read_text())
  assert len(initial['sources'])==len(final['sources'])==3
  assert [(v['id'],v['payloadSHA256']) for v in initial['sources']]==[(v['id'],v['payloadSHA256']) for v in final['sources']]
  caches=sum(v['legacyVector'] is not None for v in initial['sources']);assert caches==row['legacyAppleParents']==(3 if row['provider']=='apple' or row['phase']=='before' else 0)
  for stage in [initial,final]:
   for v in stage['sources']:
    if v['legacyVector'] is not None:assert v['legacyModelID']=='apple-nl-sentence-en-v1' and len(v['legacyVector'])==512 and all(math.isfinite(x) for x in v['legacyVector']) and math.isclose(math.fsum(x*x for x in v['legacyVector']),1,abs_tol=1e-4)
   for v in stage['vectors']:
    dim=512 if v['modelID']=='apple-nl-sentence-en-v1' else 1024
    assert v['modelID'] in ['apple-nl-sentence-en-v1',qwen] and v['dimension']==dim and len(v['vector'])==dim
    assert all(math.isfinite(x) for x in v['vector']) and math.isclose(math.fsum(x*x for x in v['vector']),1,abs_tol=1e-4)
  identity='apple-nl-sentence-en-v1' if row['provider']=='apple' else qwen
  ids={v['id'] for v in final['sources'] if v['legacyModelID']==identity and v['legacyVector'] is not None}|{v['id'] for v in final['vectors'] if v['modelID']==identity}
  assert len(ids)==row['selectedParentsAfterRebuild']==3
  if row['provider']=='ollama':assert row['ollamaRecapRowsBeforeRebuild']==(1 if row['phase']=='after' else 0)
 for row in cli['privacy']:assert row['honorsSavedChoice']==(row['phase']=='after' or row['savedRedaction'])
 if folder=='cli-pairs':
  assert len(cli['explicitUnavailableBackendKeywordReads'])==2
  for row in cli['explicitUnavailableBackendKeywordReads']:
   hits=json.loads((root/folder/('outage-'+row['phase']+'-keyword.stdout')).read_text());assert len(hits)==row['keywordHits']==1 and hits[0]['memory']['id']==row['sourceID']
 else:
  assert cli['normalAppFilesUnchanged']==34 and len(cli['unavailableSelectedBackend'])==1
  row=cli['unavailableSelectedBackend'][0];hits=json.loads((root/folder/'outage-after-keyword.stdout').read_text());assert len(hits)==1 and hits[0]['memory']['id']==row['sourceID']
pii=json.loads((root/'native-pii/result.json').read_text());log=(root/'native-pii/test.log').read_text()
actual=re.findall(r"Test Case '-\[([^\]]+)\]' (passed|skipped|failed) \(",log)
assert pii['exitCode']==0 and pii['counts']=={'passed':3,'skipped':0,'failed':0} and len(actual)==3 and all(s=='passed' for _,s in actual)
assert pii['logSHA256']==sha(root/'native-pii/test.log')
print(json.dumps({'retainedFilesVerified':len(manifest),'modes':summary,'authoredNativeCases':native_cases,'nativeParentVectorRows':vectors,'qwenModelID':qwen,'pairedCLIProcesses':46,'normalPackageCLIProcesses':23,'nativePIISupplement':pii['counts'],'scope':'Recomputed log counts, vector identities/norms, selected policy, source/payload contracts and actual CLI observations. Native ASR/hardware are owned substitutes. Not archive authentication, speech/answer quality, physical recording or energy.'},indent=2))
