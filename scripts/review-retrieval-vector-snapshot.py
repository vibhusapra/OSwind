#!/usr/bin/env python3
"""Read a closed public benchmark snapshot; no models, network or writer APIs."""
from pathlib import Path
import argparse,hashlib,json,sqlite3,struct,math,collections
p=argparse.ArgumentParser(description=__doc__);p.add_argument('--prepared',type=Path,required=True);p.add_argument('--library',type=Path,required=True);p.add_argument('--model',required=True);p.add_argument('--dimension',type=int,required=True);args=p.parse_args();plan=json.loads((args.prepared/'protocol.json').read_text());docs={v['_id']:v for v in map(json.loads,(args.prepared/'corpus.jsonl').read_text().splitlines())};prefix=plan['nativeIDPrefix'];expected={prefix+key:value for key,value in docs.items()};assert len(expected)==17405;model=args.model;dimension=args.dimension;assert dimension in [512,1024];checked=0;norms=[]
def inspect(blob):
 global checked
 assert len(blob)==dimension*4;values=struct.unpack('<'+str(dimension)+'f',blob);assert all(math.isfinite(v) for v in values);norm=math.fsum(v*v for v in values);assert math.isclose(norm,1,rel_tol=0,abs_tol=1e-4);norms.append(norm);checked+=1
c=sqlite3.connect(f'file:{(args.library/"memory.sqlite").resolve()}?mode=ro&immutable=1',uri=True)
try:
 rows=c.execute('select id,title,text,app,url from memories').fetchall();assert len(rows)==len(expected);hashes={};texts={}
 for id,title,text,app,url in rows:
  assert id in expected and title==expected[id]['title'] and text==expected[id]['text'] and app=='' and url is None
  hashes[id]=hashlib.sha256(('\n'.join([title,app,url or '',text])).encode()).hexdigest();texts[id]=text.encode('utf-16-le')
 parents=c.execute('select id,embedding from memories m where embedding_model=? and embedding is not null and not exists(select 1 from semantic_vectors v where v.memory_id=m.id and v.model=?) union all select memory_id,vector from semantic_vectors where model=?',(model,model,model)).fetchall();assert len(parents)==len(expected) and {v[0] for v in parents}==set(expected)
 for id,blob in parents:inspect(blob)
 for id,contentHash in c.execute('select memory_id,content_hash from semantic_vectors where model=?',(model,)):assert hashes[id]==contentHash
 manifests={id:(count,version,contentHash) for id,count,version,contentHash in c.execute('select memory_id,count,version,content_hash from passage_manifests where model=?',(model,))};needed={id for id,body in texts.items() if len(body)>4800};assert needed<=set(manifests)<=set(expected)
 passages=collections.defaultdict(list)
 for id,ordinal,start,length,dim,blob in c.execute('select memory_id,ordinal,start,length,dimension,vector from semantic_passages where model=? order by memory_id,ordinal',(model,)):
  assert dim==dimension and id in expected and start>=0 and length>0 and (start+length)*2<=len(texts[id]);texts[id][start*2:(start+length)*2].decode('utf-16-le');inspect(blob);passages[id].append((ordinal,start,length))
 for id,(count,version,contentHash) in manifests.items():
  assert version==1 and contentHash==hashes[id] and count==len(passages[id])
  if len(texts[id])<=4800:assert count==0
  else:
   assert count>0;items=passages[id];assert [v[0] for v in items]==list(range(1,count+1)) and items[0][1]==0 and items[-1][1]+items[-1][2]==len(texts[id])//2
   for previous,current in zip(items,items[1:]):assert previous[1]<current[1]<=previous[1]+previous[2]
finally:c.close()
print(json.dumps({'modelID':model,'dimension':dimension,'originalSources':len(expected),'sourceVectors':len(parents),'passageManifests':len(manifests),'longSourcesRequiringManifests':len(needed),'passageVectors':sum(map(len,passages.values())),'allStoredVectorsFiniteNormalized':checked,'minimumSquaredNorm':min(norms),'maximumSquaredNorm':max(norms),'allStoredContentHashesMatchOriginals':True,'longSourceRangesCoverFullOriginalUTF16WithoutGaps':True,'scope':'Immutable SQLite read, exact original strings/content hashes, all vector values/norms, manifest ownership/counts/version and valid UTF16/full-source coverage. Does not independently reconstruct grapheme partition choices or rerun inference/energy/answer tests.'},indent=2))
