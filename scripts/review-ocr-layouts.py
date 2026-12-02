#!/usr/bin/env python3
"""Compare original/native/retained OCR layout output without neural execution."""
from pathlib import Path
import argparse,hashlib,importlib.util,json,math
spec=importlib.util.spec_from_file_location('unicode_metrics',Path(__file__).with_name('review-multilingual-ocr.py'));module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
p=argparse.ArgumentParser(description=__doc__);p.add_argument('--root',type=Path,required=True);p.add_argument('--fixture',type=Path,required=True);p.add_argument('--proposal',type=Path);p.add_argument('--output',type=Path,required=True);a=p.parse_args();load=lambda p:json.loads(p.read_text());sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest();fixture=load(a.fixture);assert (a.root/'fixture.json').read_bytes()==a.fixture.read_bytes();ids={v['id']+'-'+s['id'] for v in fixture['items'] for s in fixture['styles']};assert len(ids)==10 and {p.stem for p in a.root.glob('*.json') if p.name!='fixture.json'}==ids
cases=[];regressions=[];proposal_gains=[]
for item in fixture['items']:
    for style in fixture['styles']:
        cid=item['id']+'-'+style['id'];value=load(a.root/(cid+'.json'));expected='\n'.join(line for column in item['columns'] for line in column['lines']);assert value['id']==cid and value['expected']==expected and value['expectedFlow']==item['expectedFlow'];native=[v['text'] for v in value['native']];assert native
        for route in ['native','visual','snapshot','pixelBuffer']:
            assert [v['text'] for v in value[route]]==native
            for box in value[route]:assert all(math.isfinite(box[k]) for k in ['x','y','width','height']) and box['width']>0 and box['height']>0
        record={'id':cid,'expectedFlow':item['expectedFlow'],'metrics':module.metrics(expected,'\n'.join(native)),'imageSHA256':sha(a.root/(cid+'.png')),'rawOutputSHA256':sha(a.root/(cid+'.json')),'nativeTextOrderRetainedByEveryProductPath':True}
        if a.proposal:
            proposed=load(a.proposal/(cid+'.json'));assert proposed['expected']==expected and [v['text'] for v in proposed['native']]==native and sha(a.proposal/(cid+'.png'))==record['imageSHA256'];order=[v['text'] for v in proposed['visual']];assert sorted(order)==sorted(native)
            if order!=native and not item['expectedFlow']:regressions.append(cid)
            before=record['metrics']['visible']['CER'];after=module.metrics(expected,'\n'.join(order))['visible']['CER']
            if after<before:proposal_gains.append(cid)
            record['unshippedProposal']={'changedOrder':order!=native,'visibleCER':after}
        cases.append(record)
result={'state':'independently-reviewed-fixed-layouts','cases':10,'perCase':cases,'nativeTextOrderRetainedAcrossProductPaths':10,'proposalColumnRegressions':regressions,'proposalFlowGains':proposal_gains,'scope':'Independent original-text/shape/route and retained order/metric/image equivalence checks. Native control is an actual original-config Vision request, not the old app binary. Synthetic BGRA path is not physical capture. Passing collection does not imply all flow text orders are correct.'};a.output.write_text(json.dumps(result,indent=2,ensure_ascii=False)+'\n');print(json.dumps({k:v for k,v in result.items() if k!='perCase'}))
