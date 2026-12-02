#!/usr/bin/env python3
"""Independently replay archived technical retrieval results without models."""
from pathlib import Path
import argparse,csv,hashlib,json,math,sqlite3,subprocess,sys
p=argparse.ArgumentParser(description=__doc__);p.add_argument('--root',type=Path,required=True);p.add_argument('--app',type=Path);args=p.parse_args();root=args.root.resolve();prepared=root/'prepared-v1';load=lambda p:json.loads(p.read_text());sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest();plan=load(prepared/'protocol.json')
for name,checksum in plan['inputs'].items():assert sha(prepared/name)==checksum
assert sha(root/'source-programs/external-retrieval.py')==plan['runnerSHA256']
assert plan['datasetKey']=='cqadupstack-webmasters-test' and plan['nativeIDPrefix']=='cqa-webmasters-'
docs={v['_id']:v for v in map(json.loads,(prepared/'corpus.jsonl').read_text().splitlines())};queries={v['_id']:v['text'] for v in map(json.loads,(prepared/'queries.jsonl').read_text().splitlines())};gold={}
with (prepared/'test.tsv').open() as f:
 for row in csv.DictReader(f,delimiter='\t'):
  q,d=row['query-id'],row['corpus-id'];assert row['score']=='1' and q in queries and d in docs and d not in gold.get(q,set());gold.setdefault(q,set()).add(d)
assert len(docs)==17405 and len(queries)==len(gold)==506 and sum(map(len,gold.values()))==1395
appVerified=False
if args.app is not None:
 assert {str(p.relative_to(args.app)):sha(p) for p in args.app.rglob('*') if p.is_file()}==plan['appFiles'];appVerified=True
identities={'apple':'apple-nl-sentence-en-v1','qwen':'ollama:qwen3-embedding:0.6b@ac6da0dfba84a81fdbfbaf330198c33cd77c4cdfc53e8bc50eb581914a15621d:desktop-v1:d1024'};profiles={};orders={}
for label in ['apple','qwen']:
 candidate=root/(label+'-v1');run=candidate if label=='apple' else candidate/'queries-v1';report=load(run/'result.json');protocol=plan if label=='apple' else load(run/'protocol.json');assert sha(prepared/'protocol.json' if label=='apple' else run/'protocol.json')==report['protocolSHA256'];invocations=load(run/'invocations.json');lookup={(v['label'].split('/')[1],v['label'].split('/')[2]):v for v in invocations if v['label'].startswith('search/')} if label=='apple' else {(v['mode'],v['query']):v for v in invocations};assert len(lookup)==1518
 executionRoot=next(v for v in invocations if v['label']=='import')['argv'][2] if label=='apple' else load(candidate/'native-qwen-index.started.json')['argv'][2]
 assert Path(executionRoot).is_absolute() and Path(executionRoot).name=='library'
 saved=load(candidate/'library/settings.json');configured=load(candidate/('config.stdout.json' if label=='apple' else 'indexed-config.stdout.json'));assert saved==configured and configured['privacy']['redactSecrets'] is False and configured['search']['provider']==('apple' if label=='apple' else 'ollama')
 if label=='qwen':assert configured['search']['model']=='qwen3-embedding:0.6b' and configured['search']['endpoint']=='http://127.0.0.1:11434'
 c=sqlite3.connect(f'file:{(candidate/"library/memory.sqlite").resolve()}?mode=ro&immutable=1',uri=True)
 try:rows=c.execute('select id,title,text,app,kind from memories').fetchall()
 finally:c.close()
 assert len(rows)==17405 and len({v[0] for v in rows})==17405
 for id,title,text,app,kind in rows:
  assert id.startswith('cqa-webmasters-');original=docs[id.removeprefix('cqa-webmasters-')];assert [title,text,app,kind]==[original['title'],original['text'],'','note']
 ranks=load(run/'rankings.json');count=0;totals={};order={};warnings={};modelIDs={};failures=[]
 for mode in ['keyword','hybrid','semantic']:
  sums={};order[mode]={}
  for q,expected in gold.items():
   stem=(run/'search'/mode/q) if label=='apple' else run/mode/q;observation=load(stem.with_suffix('.observation.json'));assert observation==lookup[mode,q];stdout=stem.with_suffix('.stdout.json');stderr=stem.with_suffix('.stderr.log');assert sha(stdout)==observation['stdoutSHA256'] and sha(stderr)==observation['stderrSHA256'];argv=observation['argv'];assert argv[0]==plan['cli'] and argv[1]=='--data' and argv[2]==executionRoot and argv[3:]==['search','--preview','--details','--literal','--mode',mode,'--limit','100',queries[q]]
   if observation['exitCode']!=0:failures.append({'query':q,'mode':mode,'exitCode':observation['exitCode']});ids=[]
   else:
    reply=load(stdout);scope=reply['resolution']['filter'];assert scope['query']==queries[q] and scope['limit']==100 and not any(scope.get(k) for k in ['app','kind','start','end','speaker','tag','entityID','recordingScope']);identity=None if mode=='keyword' else identities[label];assert reply.get('modelID')==identity;ids=[]
    for hit in reply['hits']:
     memory=hit['memory'];id=memory['id'].removeprefix('cqa-webmasters-');assert memory['id'].startswith('cqa-webmasters-') and id in docs;assert memory['title']==docs[id]['title'] and memory['text']==docs[id]['text'] and memory['kind']=='note' and memory['app']=='' and math.isfinite(hit['score']);ids.append(id);count+=1
    assert len(ids)<=100 and len(ids)==len(set(ids))
    for warning in reply['warnings']:warnings[mode+':'+warning]=warnings.get(mode+':'+warning,0)+1
    modelIDs[mode+':'+str(reply.get('modelID'))]=modelIDs.get(mode+':'+str(reply.get('modelID')),0)+1
   assert ranks[mode][q]==ids;order[mode][q]=ids
   for k in [1,5,10,20,100]:
    positions=[i for i,d in enumerate(ids[:k],1) if d in expected];metrics={f'nDCG@{k}':math.fsum(1/math.log2(i+1) for i in positions)/math.fsum(1/math.log2(i+1) for i in range(1,min(k,len(expected))+1)),f'Recall@{k}':len(positions)/len(expected),f'Precision@{k}':len(positions)/k,f'MRR@{k}':1/min(positions) if positions else 0.0}
    for key,value in metrics.items():assert math.isclose(value,report['metrics'][mode]['perQuery'][q][key],rel_tol=0,abs_tol=1e-13);sums.setdefault(key,[]).append(value)
  totals[mode]={key:math.fsum(values)/506 for key,values in sums.items()}
  for key,value in totals[mode].items():assert math.isclose(value,report['metrics'][mode]['macro'][key],rel_tol=0,abs_tol=1e-13)
 assert failures==report['failures'] and warnings==report['warnings'] and modelIDs==report['models' if label=='apple' else 'modelIDs'];assert report['attempts']==1518
 profiles[label]={'attempts':1518,'originalSources':17405,'returnedOriginalBodies':count,'macro':totals,'failures':len(failures),'warnings':warnings};orders[label]=order
assert orders['apple']['keyword']==orders['qwen']['keyword'];vectorResults={}
for label,dimension in [('apple',512),('qwen',1024)]:
 command=[sys.executable,str(root/'source-programs/review-retrieval-vector-snapshot.py'),'--prepared',str(prepared),'--library',str(root/(label+'-v1')/'library'),'--model',identities[label],'--dimension',str(dimension)];p=subprocess.run(command,capture_output=True);assert p.returncode==0,p.stderr.decode();vectorResults[label]=json.loads(p.stdout)
print(json.dumps({'state':'independently-reviewed-archived-technical-profiles','actualAppFilesReverified':appVerified,'profiles':profiles,'vectors':vectorResults,'keywordOrdersIdentical':506,'scope':'Offline independent raw-question/reply/source/rank/metric and immutable SQLite-vector checks. Imports no collector/scorer, starts no models/services. Optional actual package verification is explicit. No capture/answer/power/competitor or hostile rewritten-archive authentication claim.'},indent=2))
