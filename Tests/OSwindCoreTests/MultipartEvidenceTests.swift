import XCTest
import CryptoKit
@testable import OSwindCore

enum MultipartEvidenceFixture {
    static let facts = ["Halcyon owner is Lina.", "Halcyon region is Oslo.", "Halcyon deadline is Thursday.", "Halcyon capacity is 640."]
    static let query = "Halcyon owner region deadline capacity"
    static func separated(_ facts:[String], padding:Int = 100, unicode:Bool = false) -> String {
        let gap = String(repeating:unicode ? "👨‍👩‍👧‍👦 Cafe\u{301} background unchanged. " : "Background context remains unchanged. ",count:padding)
        return gap + facts.joined(separator:"\n"+gap+"\n") + gap
    }
    static func assertLiteral(_ source:String,ranges:[NSRange],file:StaticString = #filePath,line:UInt = #line) {
        let text=source as NSString
        for range in ranges {
            XCTAssertGreaterThanOrEqual(range.location,0,file:file,line:line)
            XCTAssertGreaterThan(range.length,0,file:file,line:line)
            XCTAssertLessThanOrEqual(NSMaxRange(range),text.length,file:file,line:line)
            XCTAssertEqual(text.rangeOfComposedCharacterSequences(for:range),range,file:file,line:line)
        }
        for pair in zip(ranges,ranges.dropFirst()) {XCTAssertLessThan(NSMaxRange(pair.0),pair.1.location,file:file,line:line)}
    }
}

final class MultipartEvidenceTests:XCTestCase {
    func testThreeDistantRequestedFactsFitTheSameExcerptBudget() {
        let facts=Array(MultipartEvidenceFixture.facts.prefix(3)),source=MultipartEvidenceFixture.separated(facts)
        let excerpt=EvidenceText.excerpt(source,query:"Halcyon owner region deadline",budget:420)
        for fact in facts {XCTAssertTrue(excerpt.contains(fact),fact)}
        XCTAssertLessThanOrEqual(excerpt.utf16.count,450)
    }
    func testFourDistantRequestedFactsRemainLiteralAndOrdered() {
        let source=MultipartEvidenceFixture.separated(MultipartEvidenceFixture.facts)
        let ranges=EvidenceText.excerptRanges(source,query:MultipartEvidenceFixture.query,budget:480)
        MultipartEvidenceFixture.assertLiteral(source,ranges:ranges)
        let excerpt=EvidenceText.excerpt(source,query:MultipartEvidenceFixture.query,budget:480)
        for fact in MultipartEvidenceFixture.facts {XCTAssertTrue(excerpt.contains(fact),fact)}
        XCTAssertLessThanOrEqual(ranges.count,4);XCTAssertLessThanOrEqual(excerpt.utf16.count,520)
    }
    func testFourUnicodeFactsPreserveComposedCharacters() {
        let facts=["杭州 负责人是Lina。", "杭州 region is Oslo.", "杭州 上线时间是周四。", "杭州 retention is fourteen days."]
        let source=MultipartEvidenceFixture.separated(facts,unicode:true),query="杭州 负责人 region 上线 retention"
        let ranges=EvidenceText.excerptRanges(source,query:query,budget:600)
        MultipartEvidenceFixture.assertLiteral(source,ranges:ranges)
        let excerpt=EvidenceText.excerpt(source,query:query,budget:600)
        for fact in facts {XCTAssertTrue(excerpt.contains(fact),fact)}
        XCTAssertFalse(excerpt.contains("�"));XCTAssertLessThanOrEqual(excerpt.utf16.count,720)
    }
    func testDenseFactsKeepOneWindowAndSummaryKeepsHeadAndTail() {
        let block=MultipartEvidenceFixture.facts.joined(separator:" "),source=MultipartEvidenceFixture.separated([block])
        let ranges=EvidenceText.excerptRanges(source,query:MultipartEvidenceFixture.query,budget:480)
        XCTAssertEqual(ranges.count,1)
        let recap=EvidenceText.excerpt("Opening agenda. "+source+" Closing decision.",query:MultipartEvidenceFixture.query,budget:480,summary:true)
        XCTAssertTrue(recap.hasPrefix("Opening agenda."));XCTAssertTrue(recap.hasSuffix("Closing decision."))
    }
    func testAnswerEngineReceivesAllFourDistantFactsWithoutAModel() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-multipart-evidence-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=try MemoryStore(root:root),source=MultipartEvidenceFixture.separated(MultipartEvidenceFixture.facts)
        defer {try? store.close()}
        try store.insert(Memory(id:"owned-four-facts",kind:.note,app:"Owned",title:"Halcyon reference",text:source))
        let answer=try await AnswerEngine(store:store,embedder:LocalEmbedder()).answer(MultipartEvidenceFixture.query,configuration:AIConfiguration(),interpretQuery:false)
        XCTAssertEqual(answer.provider,"evidence");XCTAssertEqual(answer.sources.map(\.id),["owned-four-facts"])
        for fact in MultipartEvidenceFixture.facts {XCTAssertTrue(answer.text.contains(fact),fact)}
        XCTAssertTrue(answer.warnings.contains {$0.contains("bounded excerpts")})
        XCTAssertEqual(try store.get("owned-four-facts")?.text,source)
    }
    func testAudioEvidenceKeepsFourFactsWithOriginalSpeakerAndTimeAnnotations() throws {
        let gap=String(repeating:"Background context remains unchanged. ",count:100)
        var chunks=[gap]
        for fact in MultipartEvidenceFixture.facts {chunks += [fact,gap]}
        let text=chunks.joined(separator:" ")
        let segments=chunks.enumerated().map {index,body in TranscriptSegment(start:Double(index*3),end:Double(index*3+2),text:body,speaker:index%2==0 ? nil:"Voice"+String(index))}
        let transcript=SpeechTranscript(text:text,duration:Double(chunks.count*3),segments:segments,model:"owned-fixture")
        var memory=Memory(id:"owned-audio-four",kind:.audio,text:text);memory.transcript=transcript
        XCTAssertNotNil(AudioEvidence.spans(transcript))
        let evidence=SearchHit(memory:memory,score:1,match:"owned").answerEvidence(query:MultipartEvidenceFixture.query,budget:480)
        for (index,fact) in MultipartEvidenceFixture.facts.enumerated() {
            XCTAssertTrue(evidence.contains(fact),fact)
            XCTAssertTrue(evidence.contains("speaker \"Voice"+String(index*2+1)+"\""))
        }
        XCTAssertTrue(evidence.contains("segment time"));XCTAssertFalse(evidence.contains("Further source spans omitted"))
    }
    func testVisualEvidenceKeepsFourFactsAtTheirRecordedFrameOffsets() throws {
        let gap=String(repeating:"Background context remains unchanged. ",count:100)
        let frames=MultipartEvidenceFixture.facts.enumerated().map {VisualFrame(time:Double($0.offset*2),text:gap+"\n"+$0.element+"\n"+gap)}
        let recording=try VisualRecording(duration:8,width:640,height:480,codec:"hevc",hardwareRequired:true,frames:frames).validated()
        var memory=Memory(id:"owned-visual-four",kind:.screen,text:recording.text);memory.visualRecording=recording
        let evidence=SearchHit(memory:memory,score:1,match:"owned").answerEvidence(query:MultipartEvidenceFixture.query,budget:480)
        for (index,fact) in MultipartEvidenceFixture.facts.enumerated() {
            XCTAssertTrue(evidence.contains(fact),fact)
            XCTAssertTrue(evidence.contains(String(format:"frame time %.3f s",Double(index*2))))
        }
        XCTAssertFalse(evidence.contains("Further frames omitted"))
    }
}

final class MultipartEvidencePerformanceTests:XCTestCase {
    func testOwnedExcerptSelectionCost() throws {
        guard let output=ProcessInfo.processInfo.environment["OSWIND_MULTIPART_EXCERPT_TIMINGS"] else {throw XCTSkip("Opt-in authored lexical excerpt measurement")}
        struct Case {let name:String,text:String,query:String,budget:Int;var summary=false}
        let facts=MultipartEvidenceFixture.facts
        let terms=(0..<24).map {"topic"+String($0)+"marker"}
        let cases:[Case]=[
            .init(name:"three-separated",text:MultipartEvidenceFixture.separated(Array(facts.prefix(3))),query:"Halcyon owner region deadline",budget:420),
            .init(name:"four-separated",text:MultipartEvidenceFixture.separated(facts),query:MultipartEvidenceFixture.query,budget:480),
            .init(name:"four-unicode",text:MultipartEvidenceFixture.separated(facts,unicode:true),query:MultipartEvidenceFixture.query,budget:600),
            .init(name:"dense-one-window",text:MultipartEvidenceFixture.separated([facts.joined(separator:" ")]),query:MultipartEvidenceFixture.query,budget:480),
            .init(name:"long-separated",text:MultipartEvidenceFixture.separated(facts,padding:4000),query:MultipartEvidenceFixture.query,budget:800),
            .init(name:"twenty-four-terms",text:MultipartEvidenceFixture.separated(terms.map {$0+" has a recorded value."},padding:15),query:terms.joined(separator:" "),budget:800),
            .init(name:"tiny-budget",text:MultipartEvidenceFixture.separated(facts),query:MultipartEvidenceFixture.query,budget:100),
            .init(name:"unanchored",text:MultipartEvidenceFixture.separated(facts),query:"unmatchedneedle",budget:800),
            .init(name:"summary",text:MultipartEvidenceFixture.separated(facts),query:MultipartEvidenceFixture.query,budget:800,summary:true)
        ]
        func hash(_ text:String)->String {SHA256.hash(data:Data(text.utf8)).map {String(format:"%02x",$0)}.joined()}
        var observations=[[String:Any]](),definitions=[[String:Any]]()
        for item in cases {
            definitions.append(["name":item.name,"sourceSHA256":hash(item.text),"querySHA256":hash(item.query),"sourceUTF16":item.text.utf16.count,"budget":item.budget,"summary":item.summary])
            for index in -2..<15 {
                let start=DispatchTime.now().uptimeNanoseconds
                let ranges=EvidenceText.excerptRanges(item.text,query:item.query,budget:item.budget,summary:item.summary)
                let nanoseconds=DispatchTime.now().uptimeNanoseconds-start
                MultipartEvidenceFixture.assertLiteral(item.text,ranges:ranges)
                XCTAssertLessThanOrEqual(ranges.count,4)
                let source=item.text as NSString,fragments=ranges.map {source.substring(with:$0)}
                let present=facts.filter {fact in fragments.contains {$0.contains(fact)}}
                if index>=0 {observations.append(["case":item.name,"sample":index,"nanoseconds":nanoseconds,"ranges":ranges.map {["start":$0.location,"length":$0.length]},"literalFactsPresent":present])}
            }
        }
        let record:[String:Any]=["scope":"Authored pure lexical excerptRanges selection; two warmups then15 samples for each of9 cases. Not model quality, retrieval/hydration/rendering, energy or competitor measurement.","cases":definitions,"observations":observations]
        let data=try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:URL(fileURLWithPath:output),options:.withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:output)
    }
}
