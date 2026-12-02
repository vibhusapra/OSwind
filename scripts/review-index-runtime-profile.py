#!/usr/bin/env python3
from pathlib import Path
import json,hashlib,sqlite3,sys,math,struct,unicodedata,argparse
parser=argparse.ArgumentParser(description='Read an archived native indexing trace without importing its driver or making model requests.');parser.add_argument('--root',type=Path,required=True);parser.add_argument('--app',type=Path);args=parser.parse_args();root=args.root.resolve();load=lambda p:json.loads(p.read_text());sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest();plan=load(root/'protocol.json');result=load(root/'result.json');assert sha(root/'run-v1.py')==plan['driverSHA256'];assert sha(root/'public-corpus.json')==plan['corpusSHA256'];source=root/'original-import.json';assert sha(source)==plan['sourceSHA256'];corpus=load(root/'public-corpus.json');assert corpus==sorted(load(source),key=lambda v:v['id'])[:plan['sourceCount']];assert len(corpus)==plan['sourceCount'];original={v['id']:v for v in corpus};identity=plan['modelID'];app=args.app;appVerified=False
if app is not None:
 assert {str(p.relative_to(app)):sha(p) for p in app.rglob('*') if p.is_file()}==plan['appFiles'];appVerified=True
for label in ['runtime-before.json','runtime-after.json']:
 v=load(root/label);selected=next(x for x in v['tags']['models'] if x['name']=='qwen3-embedding:0.6b');assert selected['digest']=='ac6da0dfba84a81fdbfbaf330198c33cd77c4cdfc53e8bc50eb581914a15621d' and not selected.get('remote_host') and not selected.get('remote_model')
assert load(root/'runtime-before.json')['version']==load(root/'runtime-after.json')['version']
def simple(value):
 # Establish scalar/grapheme equivalence for this fixed public corpus before
 # using Python slices to independently reconstruct Swift Character slices.
 for c in value:assert c not in ['\r','\u200d'] and unicodedata.category(c) not in ['Mn','Mc','Me','Cs'] and not ('\u1100'<=c<='\u11ff') and not (0x1f1e6<=ord(c)<=0x1f1ff)
 return value
expectedCalls=[['index identity']];ranges={}
for first in range(0,len(corpus),16):
 batch=corpus[first:first+16];texts=[]
 for memory in batch:
  for key in ['title','text','app']:simple(memory[key])
  assert memory['app']=='' and not memory.get('url');text='\n'.join([memory['title'],'','',memory['text']]);assert len(text)<12000;texts.append(text)
 expectedCalls.append(texts)
 for memory in batch:
  text=memory['text'];items=[];wanted=[]
  if len(text.encode('utf-16-le'))//2>2400:
   start=0;context='\n'.join([memory['title'][:160],'',''])
   while start<len(text):
    end=min(start+1200,len(text));body=text[start:end];items.append(context+'\n'+body);wanted.append((len(text[:start].encode('utf-16-le'))//2,len(body.encode('utf-16-le'))//2))
    if end==len(text):break
    start+=1000
  ranges[memory['id']]=wanted
  for offset in range(0,len(items),8):expectedCalls.append(items[offset:offset+8])
events=[json.loads(line) for line in (root/'http-events.jsonl').read_text().splitlines()];assert len(events)==3*len(expectedCalls)
for offset,inputs in enumerate(expectedCalls):
 before,event,after=events[offset*3:offset*3+3];assert [(v['method'],v['path']) for v in [before,event,after]]==[('GET','/api/tags'),('POST','/api/embed'),('GET','/api/tags')]
 assert event['inputs']==len(inputs) and event['vectors']==len(inputs) and event['dimensions']==[1024] and event['model']=='qwen3-embedding:0.6b';assert event['inputCharacters']==sum(len(v) for v in inputs);assert event['inputSHA256']==hashlib.sha256(json.dumps(inputs,ensure_ascii=False,separators=(',',':')).encode()).hexdigest()
 for value in [before,event,after]:assert value['status']==200 and 'error' not in value and 0<=value['upstreamSeconds']<=value['proxyTotalSeconds'] and value['responseBytes']>0
 assert before['startedMonotonic']<=event['startedMonotonic']<=after['startedMonotonic']
connection=sqlite3.connect(f'file:{(root/"owned-library/memory.sqlite").resolve()}?mode=ro&immutable=1',uri=True)
checkedVectors=0
def vector(blob,dimension):
 global checkedVectors
 assert dimension==1024 and len(blob)==4096;values=struct.unpack('<1024f',blob);assert all(math.isfinite(v) for v in values);assert math.isclose(math.fsum(v*v for v in values),1,rel_tol=0,abs_tol=1e-4);checkedVectors+=1
try:
 rows=connection.execute('select id,title,text,app,kind from memories').fetchall();assert len(rows)==len(original)
 for id,title,text,app,kind in rows:assert (title,text,app,kind)==(original[id]['title'],original[id]['text'],'','note')
 baseRows=connection.execute('select memory_id,dimension,vector,content_hash from semantic_vectors where model=?',(identity,)).fetchall();assert len(baseRows)==len(original);hashes={}
 for id,dimension,blob,contentHash in baseRows:assert id in original;vector(blob,dimension);hashes[id]=contentHash
 manifests=connection.execute('select memory_id,count,version,content_hash from passage_manifests where model=?',(identity,)).fetchall();assert len(manifests)==len(original)
 for id,count,version,contentHash in manifests:assert id in original and count==len(ranges[id]) and version==1 and contentHash==hashes[id]
 passages=connection.execute('select memory_id,ordinal,start,length,dimension,vector from semantic_passages where model=? order by memory_id,ordinal',(identity,)).fetchall();assert len(passages)==sum(map(len,ranges.values()))
 for id,ordinal,start,length,dimension,blob in passages:assert (start,length)==ranges[id][ordinal-1];vector(blob,dimension)
finally:connection.close()
embeds=events[1::3];assert result['requestCount']==len(events) and result['embeddingRequests']==len(embeds) and result['embeddingInputCount']==sum(map(len,expectedCalls));assert result['indexed']==result['sourceCount']==result['passageManifests']==len(original)
for key,values in [('upstreamEmbeddingSeconds',[e['upstreamSeconds'] for e in embeds]),('upstreamAllRequestSeconds',[e['upstreamSeconds'] for e in events])]:assert math.isclose(result[key],math.fsum(values),rel_tol=0,abs_tol=1e-6)
process=load(root/'index.process.json');assert process==result['indexProcess'] and process['exitCode']==0 and sha(root/'index.stdout')==process['stdoutSHA256'] and sha(root/'index.stderr')==process['stderrSHA256'];assert math.fsum(e['proxyTotalSeconds'] for e in events)<=process['seconds']
print(json.dumps({'state':'independently-reviewed-functional-profile','actualAppFilesReverified':appVerified,'originalSources':len(original),'sourceVectors':len(baseRows),'passageVectors':len(passages),'allVectorDimensionsAndNormsVerified':checkedVectors,'expectedEmbeddingCallsIndependentlyReconstructed':len(expectedCalls),'expectedInputsIndependentlyReconstructed':sum(map(len,expectedCalls)),'allPublicInputHashesAndNativePassageRangesVerified':True,'requestTimingTotalsRecomputed':True,'resultSHA256':sha(root/'result.json'),'scope':'Reader imports no profiling driver and does not trust its request/input totals. Exact corpus, source rows, all source/passage vectors/ranges, independently reconstructed inputs/API order, model tag observations, timing arithmetic checked; actual app files checked only when --app is supplied. One buffered-proxy functional trace; not causal speedup, controlled repeated timing, per-operation GPU profiling or energy/product/competitor ranking.'},indent=2))
