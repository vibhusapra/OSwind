#!/usr/bin/env python3
"""Recompute retained component/native-profile relevance without model inference."""
from pathlib import Path
import argparse,csv,hashlib,json,math,subprocess,sys
p=argparse.ArgumentParser(description=__doc__);p.add_argument('--root',type=Path,required=True);p.add_argument('--prepared',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
r=a.root.resolve();prepared=a.prepared.resolve();load=lambda p:json.loads(p.read_text());sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
manifest=load(r/'baseline-manifest-v1.json')
for name,expected in manifest['files'].items():assert sha(r/'baseline'/name)==expected
component_output=a.output.with_name(a.output.stem+'-components.json')
child=subprocess.run([sys.executable,str(Path(__file__).with_name('review-openrecall-components.py')),'--root',str(r),'--prepared',str(prepared),'--output',str(component_output)],capture_output=True)
assert child.returncode==0,child.stderr.decode();components=load(component_output)
docs={v['_id'] for v in map(json.loads,(prepared/'corpus.jsonl').read_text().splitlines())};queries={v['_id'] for v in map(json.loads,(prepared/'queries.jsonl').read_text().splitlines())};gold={}
with (prepared/'test.tsv').open() as f:
    for row in csv.DictReader(f,delimiter='\t'):gold.setdefault(row['query-id'],set()).add(row['corpus-id'])
profiles={'openrecallComponents':{'macro':components['macro'],'perQuery':components['perQuery']}};orders={}
for label in ['apple','qwen']:
    result=load(r/'baseline'/(label+'-result.json'));rankings=load(r/'baseline'/(label+'-rankings.json'));orders[label]=rankings
    assert result['attempts']==1518 and not result['failures'] and not result['warnings']
    for mode in ['keyword','hybrid','semantic']:
        assert set(rankings[mode])==queries;metrics={}
        for q,ids in rankings[mode].items():
            assert len(ids)<=100 and len(ids)==len(set(ids)) and set(ids)<=docs
            values={}
            for k in [1,5,10,20,100]:
                hits=[j for j,d in enumerate(ids[:k],1) if d in gold[q]]
                values.update({f'nDCG@{k}':math.fsum(1/math.log2(j+1) for j in hits)/math.fsum(1/math.log2(j+1) for j in range(1,min(k,len(gold[q]))+1)),f'Recall@{k}':len(hits)/len(gold[q]),f'Precision@{k}':len(hits)/k,f'MRR@{k}':1/min(hits) if hits else 0.0})
            for key,value in values.items():assert math.isclose(value,result['metrics'][mode]['perQuery'][q][key],rel_tol=0,abs_tol=1e-13)
            metrics[q]=values
        macro={key:math.fsum(v[key] for v in metrics.values())/506 for key in next(iter(metrics.values()))}
        for key,value in macro.items():assert math.isclose(value,result['metrics'][mode]['macro'][key],rel_tol=0,abs_tol=1e-13)
        profiles[label+mode.capitalize()]={'macro':macro,'perQuery':metrics}
assert orders['apple']['keyword']==orders['qwen']['keyword']
changes={k:[] for k in ['improved','regressed','tied']}
for q in sorted(queries,key=int):
    delta=profiles['qwenHybrid']['perQuery'][q]['nDCG@10']-profiles['openrecallComponents']['perQuery'][q]['nDCG@10'];changes['improved' if delta>1e-12 else 'regressed' if delta< -1e-12 else 'tied'].append(q)
report={'state':'independently-reviewed-component-comparison','documents':17405,'queries':506,'labels':1395,'nativeBaselineAttemptsRecomputed':3036,'nativeKeywordOrdersIdentical':506,'componentCosinesRecomputed':components['recomputedCosines'],'macro':{k:v['macro'] for k,v in profiles.items()},'perQuery':{k:v['perQuery'] for k,v in profiles.items()},'qwenHybridVsComponents':{'counts':{k:len(v) for k,v in changes.items()},'queryIDs':changes},'scope':'New component SQLite/vector/query/raw-score validation plus independent relevance recomputation of retained complete OSwind native rankings. Original OSwind raw replies/native DB/package verification remain in the separately published technical archive; those files are not repeated or re-executed here. No full-product vendor qualification or speed/power/desktop-answer ranking.'}
a.output.write_text(json.dumps(report,indent=2)+'\n');print(json.dumps({k:v for k,v in report.items() if k not in ['perQuery','qwenHybridVsComponents']}));print(json.dumps(report['qwenHybridVsComponents']['counts']))
