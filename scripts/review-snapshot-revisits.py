#!/usr/bin/env python3
"""Recompute retained authored revisit qualification; this does not execute binaries."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re

SOURCE="a6ceaa8393f576a3b5b08fd5a4fd8a98c0b3e886"
BASELINE="ccffd07f0164c222b468ed74a52ace0099851fa1"
MODES=["debug-final","full-debug","optimized","tsan"]
def read(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def inspect_log(home,stem="test",result_name="result.json"):
    result=read(home/result_name);log=(home/(stem+".log")).read_text()
    actual=re.findall(r"Test Case '-\[([^\]]+)\]' (passed|skipped|failed) \(",log)
    counts={state:sum(z==state for _,z in actual) for state in ["passed","skipped","failed"]}
    assert actual and counts==result["counts"] and [list(x) for x in actual]==result["methods"]
    assert sha(home/(stem+".log"))==result["logSHA256"]
    return result,actual,log

def review(root):
    manifest=read(root/"MANIFEST.json")
    files={str(p.relative_to(root)) for p in root.rglob("*") if p.is_file() and p.name!="MANIFEST.json"}
    assert files==set(manifest)
    for name,meta in manifest.items():
        rel=Path(name);assert not rel.is_absolute() and ".." not in rel.parts
        p=root/rel;assert not p.is_symlink() and p.stat().st_size==meta["bytes"] and sha(p)==meta["sha256"],name
    pins=read(root/"final-inputs.json")
    for name in read(root/"changed-inputs.json"):
        assert sha(root/"source"/name)==pins[name]
    lock=read(root/"dependency-lock.json");assert lock["committedLockfileMatched"] and lock["packageResolvedSHA256"]==sha(root/"source/Package.resolved") and len(lock["declaredPins"])==11
    baseline=read(root/"baseline/provenance.json")
    assert baseline["runtimeCommit"]==BASELINE and baseline["allTrackedSourcesMatchedCommit"]
    assert baseline["finalTestSHA256"]==sha(root/"source/Tests/OSwindCoreTests/SnapshotRevisitTests.swift")
    old,methods,_=inspect_log(root/"baseline")
    assert old["exitCode"]!=0 and old["counts"]=={"passed":3,"skipped":0,"failed":17} and len(methods)==20
    assert baseline["testResult"]==old
    assert read(root/"baseline/restored.json")["allFourRuntimeFilesRestored"]
    outputs=[]
    for mode in MODES:
        home=root/mode;result,methods,log=inspect_log(home)
        assert result["sourceCommit"]==SOURCE and result["sourceUnchanged"] and result["qualified"] and result["exitCode"]==0
        assert result["threadSanitizerReports"]==log.count("WARNING: ThreadSanitizer")==0
        new=[z for n,z in methods if "SnapshotRevisitTests " in n];assert len(new)==20
        if mode=="full-debug":
            assert new.count("passed")==19 and new.count("skipped")==1 and result["counts"]=={"passed":3097,"skipped":220,"failed":0}
        else:
            assert result["counts"]=={"passed":240,"skipped":8,"failed":0} and all(z=="passed" for z in new)
            for provider,dimension in [("apple",512),("ollama",1024)]:
                sources=read(home/"revisits"/(provider+"-sources.json"));retrieval=read(home/"revisits"/(provider+"-retrieval.json"))
                assert len(sources)==3 and len({s["id"] for s in sources})==3
                first,_,last=sources
                assert first["imagePath"]==last["imagePath"] and first["timestamp"]<last["timestamp"]
                assert not retrieval["warnings"] and [h["memory"]["id"] for h in retrieval["hits"]]==[last["id"]]
                model=retrieval["modelID"]
                assert model=="apple-nl-sentence-en-v1" if provider=="apple" else model.startswith("ollama:qwen3-embedding:0.6b@") and model.endswith(":d1024")
                if provider=="apple":assert first["embedding"]==last["embedding"] and len(last["embedding"])==dimension
            work=read(home/"revisits/work.json")
            assert [work[k] for k in ["saved","stableSkips","ocrCalls","imageFiles","indexedParents"]]==[100,100,2,2,100]
            for key,count in [("visitMilliseconds",98),("stableMilliseconds",100)]:
                assert len(work[key])==count and all(type(v) in [int,float] and math.isfinite(v) and v>=0 for v in work[key])
        outputs.append({"mode":mode,"counts":result["counts"]})
    frozen=read(root/"frozen-engine-verification.json")
    assert frozen["sourceInputsUnchanged"] and frozen["allFilesUnchanged"] and len(frozen["manifests"])==4
    package=read(root/"package/result.json")
    assert package["state"]=="qualified-development-package" and package["sourceCommit"]==package["qualifiedSourceHead"]==SOURCE
    assert package["allFrozenEnginesSourceInputsAndPriorAppUnchanged"] and package["allAppFilesVerified"]==len(package["appFiles"])==34
    assert all(v["matchesOwnCanonicalText"] for v in package["executables"].values())
    signing=read(root/"package/development-signing.json");assert package["signing"]==signing
    assert signing["kind"]=="Apple Development" and signing["notarized"] is False and signing["noExplicitRequirementOverride"] and signing["priorRuntimeDevelopmentRequirementMatched"]
    assert all(v["exitCode"]==0 for v in signing["steps"])
    for row in package["smoke"]:
        assert row["exitCode"]==0
        for stream in ["stdout","stderr"]:assert sha(root/"package"/(row["label"]+"."+stream))==row[stream+"SHA256"]
    assert len(package["smoke"])==3
    return {"filesVerified":len(files),"modes":outputs,"baselineFailedMethods":17,"nativeProviderRevisitExecutions":6,"scope":"Recomputed retained logs, authored sources/retrieval, measured fixture samples and packaging receipts. No binary execution, natural desktop capture, power, independent competitor rank or full-v0 acceptance."}
if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument("root",type=Path);args=parser.parse_args();print(json.dumps(review(args.root),indent=2))
