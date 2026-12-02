#!/usr/bin/env python3
"""Recheck retained capture qualification logs and authored model observations."""
import argparse,collections,hashlib,json,re
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('root',type=Path);args=p.parse_args();root=args.root
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
manifest=json.loads((root/'MANIFEST.json').read_text())
for name,row in manifest.items():
 path=Path(name)
 assert not path.is_absolute() and '..' not in path.parts and (root/path).is_file(),name
 assert (root/path).stat().st_size==row['bytes'] and sha(root/path)==row['sha256'],name
summaries=[];identities=set()
for mode in ['debug-final','full-debug','optimized','tsan']:
 result=json.loads((root/mode/'result.json').read_text());log=(root/mode/'test.log').read_text()
 assert result['logSHA256']==sha(root/mode/'test.log')
 methods=re.findall(r"Test Case '-\[([^\]]+)\]' (passed|skipped|failed) \(",log)
 counts={v:sum(state==v for _,state in methods) for v in ['passed','skipped','failed']}
 assert methods==[tuple(v) for v in result['methods']] and counts==result['counts']
 assert result['qualified'] and result['exitCode']==0 and result['sourceUnchanged'] and counts['failed']==0
 assert result['threadSanitizerReports']==log.count('WARNING: ThreadSanitizer')==0
 assert result['sourceCommit']=='b9a82ff33acbe0d67576807df5337530b9cb403f'
 if mode=='full-debug':assert len(methods)==3239 and counts=={'passed':3024,'skipped':215,'failed':0}
 if mode!='full-debug':
  rows=json.loads((root/mode/'observations/result.json').read_text())['cases']
  keys={(v['mode'],v['initialProvider'],v['variant']) for v in rows}
  assert keys=={(m,p,v) for m in ['accessibility','snapshot'] for p in ['apple','ollama'] for v in ['short','long','switch']}
  assert len(rows)==12 and counts=={'passed':108,'skipped':0,'failed':0}
  for i,row in enumerate(rows,1):
   assert row==json.loads((root/mode/'observations'/f'case-{i:02d}.json').read_text())
   initial=row['initialProvider'];selected=('ollama' if initial=='apple' else 'apple') if row['variant']=='switch' else initial
   assert row['selectedProvider']==selected
   assert row['refusedTextSettingsChange']==(row['mode']=='accessibility' and row['variant']=='switch')
   assert row['dimension']==(512 if selected=='apple' else 1024)
   assert row['appleLoads']==(1 if 'apple' in [initial,selected] else 0)
   if selected=='apple':assert row['modelID']=='apple-nl-sentence-en-v1'
   else:assert row['modelID'].startswith('ollama:qwen3-embedding:0.6b@');identities.add(row['modelID'])
   assert 'Maya owns the cobalt orchid release.' in row['source']['text']
   assert bool(row['source']['imagePath'])==(row['mode']=='snapshot')
 summaries.append({'mode':mode,'counts':counts})
assert len(identities)==1,'Installed Qwen identity changed across qualifications'
print(json.dumps({'retainedFilesVerified':len(manifest),'modes':summaries,'authoredNativeCases':36,'qwenModelID':next(iter(identities)),'scope':'Recomputed log counts, file identities and authored observation contracts; retained test assertions establish the native paths. This is not authentication of a wholly rewritten archive, physical capture or an energy comparison.'},indent=2))
