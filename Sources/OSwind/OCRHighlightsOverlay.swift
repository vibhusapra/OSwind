import SwiftUI
import OSwindCore

struct OCRHighlightInput: Equatable, Sendable {
    var regions: [TextRegion]
    var query: String
    var all: Bool
}

@MainActor final class OCRHighlightModel: ObservableObject {
    typealias Selector = @Sendable (OCRHighlightInput) -> OCRRegionHighlights
    @Published private var value: OCRRegionHighlights?
    private var input: OCRHighlightInput?
    private var generation = UUID()
    private var worker: Task<OCRRegionHighlights, Never>?
    private var publication: Task<Void, Never>?
    private let selector: Selector

    init(selector: @escaping Selector = {EvidenceText.regionHighlights($0.regions,query:$0.query,all:$0.all)}) {
        self.selector = selector
    }
    func selection(for input: OCRHighlightInput) -> OCRRegionHighlights? {
        self.input == input ? value : nil
    }
    func update(_ input: OCRHighlightInput) {
        cancel();self.input = input
        let token = generation,choose = selector
        let worker = Task.detached(priority:.userInitiated) {choose(input)}
        self.worker = worker
        publication = Task { [weak self] in
            let result = await withTaskCancellationHandler {await worker.value} onCancel: {worker.cancel()}
            guard !Task.isCancelled,!result.cancelled,let self,self.generation == token else {return}
            self.value = result;self.worker = nil;self.publication = nil
        }
    }
    func cancel() {
        generation = UUID();input = nil;value = nil
        publication?.cancel();publication = nil;worker?.cancel();worker = nil
    }
    deinit {publication?.cancel();worker?.cancel()}
}

/// Selection is asynchronous and gated by the exact current regions/query/mode.
/// A changed replay frame cannot briefly draw its predecessor's rectangles.
struct OCRHighlightsOverlay: View {
    let regions: [TextRegion]
    let query: String
    let all: Bool
    let sourceSize: CGSize
    @StateObject private var model = OCRHighlightModel()
    private var input: OCRHighlightInput {.init(regions:regions,query:query,all:all)}
    var body: some View {
        GeometryReader {geometry in
            if let selection = model.selection(for:input) {
                ZStack(alignment:.topLeading) {
                    ForEach(selection.indices,id:\.self) {index in
                        let rect = ReplayVideoGeometry.regionRect(regions[index],video:sourceSize,container:geometry.size)
                        Rectangle().fill(OSwindTheme.accent.opacity(all ? 0.02:0.12))
                            .overlay {Rectangle().stroke(OSwindTheme.accent,lineWidth:all ? 1:2)}
                            .frame(width:rect.width,height:rect.height).position(x:rect.midX,y:rect.midY)
                    }
                    Text(caption(selection)).font(.caption2).padding(.horizontal,8).padding(.vertical,5)
                        .background(.regularMaterial,in:Capsule()).padding(7)
                }.frame(width:geometry.size.width,height:geometry.size.height,alignment:.topLeading)
            }
        }
        .allowsHitTesting(false)
        .onAppear {model.update(input)}
        .onChange(of:input) {model.update(input)}
        .onDisappear {model.cancel()}
    }
    private func caption(_ selection: OCRRegionHighlights) -> String {
        let message: String
        if selection.indices.isEmpty {
            if all {message = "No OCR boxes available"}
            else if !selection.hasQueryTerms {message = "No search words to highlight"}
            else {message = selection.scanLimited ? "No matches in inspected OCR text":"No OCR text matches on this frame"}
        } else {
            let noun = selection.indices.count == 1 ? "OCR box":"OCR boxes"
            message = "\(selection.indices.count) " + (all ? noun:"matching "+noun)
        }
        return message + (selection.scanLimited || selection.displayLimited ? " · some regions omitted":"")
    }
}
