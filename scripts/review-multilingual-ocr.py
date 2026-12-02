#!/usr/bin/env python3
"""Score all retained authored OCR outputs from original Unicode ground truth."""
from pathlib import Path
import argparse,hashlib,json,math,unicodedata,collections

def canonical(text,remove_whitespace):
    text=unicodedata.normalize('NFC',text)
    return ''.join(c for c in text if not c.isspace()) if remove_whitespace else ' '.join(text.split())

def distance(a,b):
    row=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        new=[i]
        for j,y in enumerate(b,1):new.append(min(new[-1]+1,row[j]+1,row[j-1]+(x!=y)))
        row=new
    return row[-1]

def metrics(expected,observed):
    values={}
    for key,remove in [('visible',True),('spaceCollapsed',False)]:
        a,b=canonical(expected,remove),canonical(observed,remove);assert a
        edit=distance(a,b);values[key]={'referenceCodepoints':len(a),'observedCodepoints':len(b),'edits':edit,'CER':edit/len(a),'exact':a==b}
    values['exactUTF8']=expected.encode()==observed.encode()
    return values

def review(root,fixture):
    load=lambda p:json.loads(p.read_text());sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    assert sha(fixture)=='3d01ac940172d64a88ea9857e727067f1c835fae54670211e915dbc0b8789909'
    matrix=load(fixture);assert (root/'fixture.json').read_bytes()==fixture.read_bytes()
    catalog=load(root/'catalog.json');assert catalog['fixtureSHA256']==sha(fixture)
    terminal=load(root/'measurement.json');assert terminal['state']=='measurement-complete' and terminal['cases']==105 and terminal['nativeCalls']==210 and terminal['nativeErrors']==terminal['renderErrors']==0
    expected_ids={v['id']+'-'+s['id'] for v in matrix['items'] for s in matrix['styles']};assert len(expected_ids)==105
    assert {p.stem for p in (root/'cases').glob('*.json')}==expected_ids
    assert {p.stem for p in (root/'images').glob('*.png')}==expected_ids
    cases=[];image_hashes=set();raw_pins={}
    for item in matrix['items']:
        for style in matrix['styles']:
            cid=item['id']+'-'+style['id'];path=root/'cases'/(cid+'.json');data=load(path);image=root/'images'/(cid+'.png')
            assert data['id']==cid and data['item']==item['id'] and data['style']==style['id'];expected='\n'.join(item['lines']);assert data['expected']==expected
            assert sha(image)==data['imageSHA256'];image_hashes.add(sha(image));raw_pins['cases/'+cid+'.json']=sha(path);raw_pins['images/'+cid+'.png']=sha(image)
            render=data['render'];assert render['missingVisibleGlyphs']==[] and render['sourceUTF16']==render['visibleUTF16']==len(expected.encode('utf-16-le'))//2 and render['resolvedFonts']
            supported=set(item['languages'])<=set(catalog['supportedLanguages']);assert data['nativeCatalogSupportsAllIdentifiers']==supported
            routes={v['route']:v for v in data['routes']};assert len(routes)==len(data['routes'])==2 and set(routes)=={'visual','snapshot'};scored={}
            for route,row in routes.items():
                assert 'error' not in row and row['text']=='\n'.join(v['text'] for v in row['regions']) and math.isfinite(row['seconds']) and row['seconds']>=0
                for region in row['regions']:assert all(math.isfinite(region[k]) for k in ['x','y','width','height']) and region['width']>0 and region['height']>0
                scored[route]=metrics(expected,row['text'])
            diagnostic=data['diagnostic']
            if supported and diagnostic['state']=='language-known-diagnostic-only':
                assert diagnostic['oracleLanguages']==item['languages'] and diagnostic['text']=='\n'.join(v['text'] for v in diagnostic['regions']);scored['oracleLanguageDiagnostic']=metrics(expected,diagnostic['text'])
            elif supported:assert diagnostic['state']=='diagnostic-error'
            else:assert diagnostic['state']=='unsupported-language-identifiers'
            cases.append({'id':cid,'item':item['id'],'name':item['name'],'style':style['id'],'nativeSupported':supported,'mixed':len(item['languages'])>1,'metrics':scored,'fontNames':render['resolvedFonts'],'rawOutputSHA256':sha(path),'imageSHA256':sha(image)})
    groups={}
    for group in ['all','supportedMonolingual','unsupported','mixed']:
        selected=[v for v in cases if group=='all' or (group=='supportedMonolingual' and v['nativeSupported'] and not v['mixed']) or (group=='unsupported' and not v['nativeSupported']) or (group=='mixed' and v['mixed'])]
        profiles={}
        for route in ['visual','snapshot','oracleLanguageDiagnostic']:
            values=[v['metrics'][route] for v in selected if route in v['metrics']]
            if values:
                profiles[route]={'cases':len(values),'macroVisibleCER':math.fsum(v['visible']['CER'] for v in values)/len(values),'microVisibleCER':sum(v['visible']['edits'] for v in values)/sum(v['visible']['referenceCodepoints'] for v in values),'macroSpaceCollapsedCER':math.fsum(v['spaceCollapsed']['CER'] for v in values)/len(values),'visibleExact':sum(v['visible']['exact'] for v in values),'spaceCollapsedExact':sum(v['spaceCollapsed']['exact'] for v in values),'exactUTF8':sum(v['exactUTF8'] for v in values),'withinFixedFivePercentBand':sum(v['visible']['CER']<=0.05 for v in values)}
        groups[group]=profiles
    return {'state':'independently-scored-complete-authored-matrix','cases':105,'uniqueRenderedImageHashes':len(image_hashes),'nativeCatalogIdentifiers':catalog['supportedLanguages'],'groups':groups,'perCase':cases,'rawFileHashes':raw_pins,'scope':'NFC Unicode-codepoint Levenshtein scoring of every original authored text. Visible CER removes all Unicode whitespace; space-collapsed CER retains word boundaries. Case/diacritics/punctuation retained. Collection success is not language-quality success. One four-line text per identifier, repeated across three styles, with declared alias duplicates. Language-known diagnostic is not the shipping profile. No natural desktop, unseen-text, physical capture, backend attribution, speed/energy or competitor claim.'}

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--root',type=Path,required=True);p.add_argument('--fixture',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args();report=review(a.root,a.fixture);a.output.write_text(json.dumps(report,indent=2,ensure_ascii=False)+'\n');print(json.dumps({k:v for k,v in report.items() if k not in ['perCase','rawFileHashes']}))
if __name__=='__main__':main()
