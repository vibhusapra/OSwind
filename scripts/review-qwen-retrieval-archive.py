#!/usr/bin/env python3
"""Verify extracted public Qwen receipts; no inference or current binary validation."""
from pathlib import Path
import csv,hashlib,json,math,sqlite3,sys,collections

candidate=Path(sys.argv[1]).resolve();base=Path(sys.argv[2]).resolve();run=candidate/'queries-v1';prepared=candidate/'dataset';load=lambda p:json.loads(p.read_text());sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest();plan=load(run/'protocol.json');report=load(run/'result.json');setup=load(candidate/'profile-protocol-v1.json');old_plan=load(prepared/'protocol.json');assert sha(run/'protocol.json')==report['protocolSHA256'];assert sha(candidate/'preparation-result-v1.json')==plan['preparationResultSHA256'];assert sha(candidate/'profile-protocol-v1.json')==plan['preparationProtocolSHA256'];assert load(candidate/'preparation-result-v1.json')['state']=='indexed'
manifest=load(candidate/'public-manifest-v1.json')
for entry in manifest['files']:
 path=candidate/entry['path'];assert path.is_relative_to(candidate) and path.is_file() and path.stat().st_size==entry['bytes'] and sha(path)==entry['sha256']

for name,expected in plan['inputs'].items():assert sha(prepared/name)==expected
docs={v['_id']:v for v in map(json.loads,(prepared/'corpus.jsonl').read_text().splitlines())};questions={v['_id']:v['text'] for v in map(json.loads,(prepared/'queries.jsonl').read_text().splitlines())};gold={}
with (prepared/'test.tsv').open() as f:
 for row in csv.DictReader(f,delimiter='\t'):
  q,d=row['query-id'],row['corpus-id'];assert row['score']=='1' and q in questions and d in docs and d not in gold.get(q,set());gold.setdefault(q,set()).add(d)
assert len(docs)==5183 and len(gold)==300 and sum(map(len,gold.values()))==339
connection=sqlite3.connect(f'file:{(candidate/"library/memory.sqlite").resolve()}?mode=ro',uri=True)
try:rows=connection.execute('SELECT id,title,text,kind,app FROM memories').fetchall()
finally:connection.close()
assert len(rows)==5183 and len(set(x[0] for x in rows))==5183
for id,title,text,kind,app in rows:expected=docs[id.removeprefix('scifact-')];assert id.startswith('scifact-') and title==expected['title'] and text==expected['text'] and kind=='note' and app==''
config=load(candidate/'indexed-config.stdout.json');assert config==load(candidate/'library/settings.json');assert config['search']['provider']=='ollama' and config['search']['model']=='qwen3-embedding:0.6b' and config['search']['endpoint']=='http://127.0.0.1:11434';assert config['privacy']['redactSecrets'] is False
invocations=load(run/'invocations.json');lookup={(v['mode'],v['query']):v for v in invocations};assert len(invocations)==len(lookup)==900
original_root=next(iter(invocations))['argv'][2];assert Path(original_root).is_absolute() and Path(original_root).name=='library';assert original_root==load(candidate/'native-qwen-index.started.json')['argv'][2]
identity='ollama:qwen3-embedding:0.6b@ac6da0dfba84a81fdbfbaf330198c33cd77c4cdfc53e8bc50eb581914a15621d:desktop-v1:d1024';assert plan['expectedModelID']==identity
for label in ['model-before.json','model-after.json']:
 state=load(run/label);assert state['model']['digest']=='ac6da0dfba84a81fdbfbaf330198c33cd77c4cdfc53e8bc50eb581914a15621d' and state['model']['name']=='qwen3-embedding:0.6b' and not state['model'].get('remote_host') and not state['model'].get('remote_model');assert state['serverVersion']==setup['serverVersion']
output={};warnings=collections.Counter();models=collections.Counter();strategies=collections.Counter();failures=[];returned_sources=0;orders={};ranks_file=load(run/'rankings.json')
for mode in ['keyword','hybrid','semantic']:
 totals=collections.defaultdict(list);orders[mode]={}
 for q,expected in gold.items():
  stem=run/mode/q;observed=load(stem.with_suffix('.observation.json'));assert observed==lookup[mode,q];assert sha(stem.with_suffix('.stdout.json'))==observed['stdoutSHA256'] and sha(stem.with_suffix('.stderr.log'))==observed['stderrSHA256'];assert observed['argv']==[plan['appCLI'],'--data',original_root,'search','--preview','--details','--literal','--mode',mode,'--limit','100',questions[q]]
  if observed['exitCode']!=0:failures.append({'query':q,'mode':mode,'exitCode':observed['exitCode']});ids=[]
  else:
   reply=load(stem.with_suffix('.stdout.json'));scope=reply['resolution']['filter'];assert scope['query']==questions[q] and scope['limit']==100 and not any(scope.get(k) for k in ['app','kind','start','end','speaker','tag','entityID','recordingScope']);assert reply.get('modelID')==(None if mode=='keyword' else identity);ids=[]
   for hit in reply['hits']:
    memory=hit['memory'];id=memory['id'].removeprefix('scifact-');assert memory['id'].startswith('scifact-') and id in docs;assert memory['title']==docs[id]['title'] and memory['text']==docs[id]['text'] and memory['kind']=='note' and memory['app']=='' and math.isfinite(hit['score']);ids.append(id);returned_sources+=1
   assert len(ids)<=100 and len(set(ids))==len(ids)
   for w in reply['warnings']:warnings[mode+':'+w]+=1
   models[mode+':'+str(reply.get('modelID'))]+=1;strategies[mode+':'+str(reply.get('strategy'))]+=1
  assert ids==ranks_file[mode][q];orders[mode][q]=ids
  for k in [1,5,10,20,100]:
   positions=[i for i,d in enumerate(ids[:k],1) if d in expected];values={f'nDCG@{k}':math.fsum(1/math.log2(i+1) for i in positions)/math.fsum(1/math.log2(i+1) for i in range(1,min(k,len(expected))+1)),f'Recall@{k}':len(positions)/len(expected),f'Precision@{k}':len(positions)/k,f'MRR@{k}':1/min(positions) if positions else 0.0}
   for key,value in values.items():assert math.isclose(report['metrics'][mode]['perQuery'][q][key],value,rel_tol=0,abs_tol=1e-13);totals[key].append(value)
  assert report['metrics'][mode]['queries']==300 and set(report['metrics'][mode]['perQuery'])==set(gold)
 output[mode]={key:math.fsum(values)/300 for key,values in totals.items()}
 for key,value in output[mode].items():assert math.isclose(report['metrics'][mode]['macro'][key],value,rel_tol=0,abs_tol=1e-13)
assert report['attempts']==900 and sorted(failures,key=lambda v:(v['query'],v['mode']))==sorted(report['failures'],key=lambda v:(v['query'],v['mode']));assert dict(warnings)==report['warnings'] and dict(models)==report['modelIDs'] and dict(strategies)==report['strategies'];assert load(run/'originals-before.json')==load(run/'originals-after.json');baseline=load(base/'run-v3/rankings.json');keyword_equal=sum(baseline['keyword'][q]==orders['keyword'][q] for q in gold)
print(json.dumps({'inspectedAttempts':900,'independentSQLiteOriginals':5183,'returnedOriginalBodiesVerified':returned_sources,'macro':output,'rawResultSHA256':sha(run/'result.json'),'allQueryAndMacroMetricsRecomputed':True,'keywordOrdersIdenticalToAppleBaseline':keyword_equal,'keywordComparisons':300,'failedProcesses':len(failures),'scope':'Portable archive reader imports no candidate runner/scorer. Original executable and model weight files are not revalidated live; archived manifests/observations are checked. All raw replies/arguments, full returned source bodies, supplied labels, model identity, native source rows and all-query denominators verified; metrics independently recomputed. No answer/capture/controlled timing/power or product ranking.'},indent=2))
