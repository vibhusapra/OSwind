"""Read retained source/SQLite/vectors/scores without native NLP or models."""
from pathlib import Path
import argparse,csv,hashlib,json,math,sqlite3
import numpy as np
p=argparse.ArgumentParser();p.add_argument('--root',type=Path,required=True);p.add_argument('--prepared',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
r=a.root.resolve();run=r/'complete-components-v1';prepared=a.prepared.resolve();load=lambda p:json.loads(p.read_text());sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
plan=load(r/'component-protocol-v1.json');process=load(run/'process.json')
assert process['state']=='complete-components-not-working-product' and process['documents']==17405 and process['queries']==506 and process['comparisons']==8806930
for name,expected in plan['inputs'].items():assert sha(prepared/name)==expected
for name,expected in process['files'].items():assert sha(run/name)==expected
docs={d['_id']:d for d in map(json.loads,(prepared/'corpus.jsonl').read_text().splitlines())};queries={d['_id']:d['text'] for d in map(json.loads,(prepared/'queries.jsonl').read_text().splitlines())}
gold={}
with (prepared/'test.tsv').open() as f:
    for row in csv.DictReader(f,delimiter='\t'):
        q,d=row['query-id'],row['corpus-id'];assert q in queries and d in docs and row['score']=='1' and d not in gold.get(q,set());gold.setdefault(q,set()).add(d)
assert len(docs)==17405 and len(queries)==len(gold)==506 and sum(map(len,gold.values()))==1395
mapping=load(run/'source-map.json');assert len(mapping)==17405 and len({v['corpusID'] for v in mapping})==17405
mapping={v['corpusID']:v for v in mapping}
db=sqlite3.connect('file:'+str(run/'library/recall.db')+'?mode=ro&immutable=1',uri=True)
rows=db.execute('SELECT id,app,title,text,timestamp,embedding FROM entries ORDER BY timestamp DESC').fetchall();assert len(rows)==17405
order=[];vectors=[]
bytime={v['timestamp']:cid for cid,v in mapping.items()};assert len(bytime)==17405
for row in rows:
    idx,app,title,text,stamp,blob=row;cid=bytime[stamp];doc=docs[cid];item=mapping[cid]
    assert idx==item['rowID'] and app=='Public CQADupStack evaluation' and title==doc['title'] and text==doc['text']
    assert hashlib.sha256(blob).hexdigest()==item['vectorSHA256']
    vector=np.frombuffer(blob,dtype='<f4');assert vector.shape==(384,) and np.isfinite(vector).all() and np.linalg.norm(vector)>0
    order.append(cid);vectors.append(vector)
db.close();assert order==load(run/'entry-order.json') and set(order)==set(docs)
scores=np.load(run/'native-scores.npy',mmap_mode='r',allow_pickle=False);qvectors=np.load(run/'query-vectors.npy',mmap_mode='r',allow_pickle=False)
assert scores.shape==(506,17405) and scores.dtype==np.float32 and qvectors.shape==(506,384)
assert np.isfinite(scores).all() and np.isfinite(qvectors).all()
matrix=np.array(vectors,dtype=np.float64);norms=np.linalg.norm(matrix,axis=1);assert np.all(norms>0)
results=list(map(json.loads,(run/'query-results.jsonl').read_text().splitlines()));assert len(results)==506 and [v['queryID'] for v in results]==sorted(queries)
positions={cid:i for i,cid in enumerate(order)};allmetrics={};maximum_error=0.0
for i,result in enumerate(results):
    q=result['queryID'];assert result['query']==queries[q];ids=result['top100'];assert len(ids)==len(set(ids))==100 and all(d in docs for d in ids)
    qv=np.array(qvectors[i],dtype=np.float64);qn=np.linalg.norm(qv);assert qn>0
    independent=(matrix@qv)/(norms*qn)
    error=float(np.max(np.abs(independent-scores[i])));maximum_error=max(maximum_error,error);assert error<0.00001
    selected=[positions[d] for d in ids];native=[float(scores[i,j]) for j in selected]
    assert native==result['top100Scores'] and all(x>=y for x,y in zip(native,native[1:]))
    # Independent partial order permits native NumPy quicksort's equal-score ties.
    omitted=np.ones(17405,dtype=bool);omitted[selected]=False;assert float(np.max(scores[i,omitted]))<=native[-1]
    metrics={}
    for k in [1,5,10,20,100]:
        hits=[j for j,d in enumerate(ids[:k],1) if d in gold[q]]
        metrics.update({f'nDCG@{k}':math.fsum(1/math.log2(j+1) for j in hits)/math.fsum(1/math.log2(j+1) for j in range(1,min(k,len(gold[q]))+1)),f'Recall@{k}':len(hits)/len(gold[q]),f'Precision@{k}':len(hits)/k,f'MRR@{k}':1/min(hits) if hits else 0.0})
    allmetrics[q]=metrics
macro={k:math.fsum(v[k] for v in allmetrics.values())/506 for k in next(iter(allmetrics.values()))}
report={'state':'independently-reviewed-complete-native-components','documents':17405,'queries':506,'labels':1395,'recomputedCosines':506*17405,'maximumFloat64CosineDifference':maximum_error,'macro':macro,'perQuery':allmetrics,'scope':'Independent original payload, raw DB/vector, complete score-matrix, original executed query and top100 partial-order/math verification. No native NLP, collector or scorer imported; no model re-inference. Confirms retained raw evidence, not hostile archive authentication. Native NumPy equal-score tie order is allowed. Components only; installation and route failures remain separate.'}
a.output.write_text(json.dumps(report,indent=2)+'\n');print(json.dumps({k:v for k,v in report.items() if k not in ['perQuery']}))
