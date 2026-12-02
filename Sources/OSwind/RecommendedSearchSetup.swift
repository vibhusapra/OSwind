import SwiftUI
import OSwindCore

extension AppModel {
    var recommendedLocalSearchModel: InstalledModel? {
        guard localModels.endpoints[.search] == settings.search.endpoint else { return nil }
        return localModels.models(for: .search).first { model in
            model.name == SearchConfiguration.defaultLocalModel && !model.isRemote &&
            model.digest.count == 64 && model.digest.allSatisfy({ $0.isASCII && $0.isHexDigit }) &&
            (model.capabilities?.contains("embedding") ?? true)
        }
    }
    var canUseRecommendedLocalSearch: Bool {
        libraryWorkAvailable && localModels.canWork && !localModels.busy &&
        !indexing && libraryWork.count(kinds: [.textRebuild, .fastIndex, .automaticText]) == 0 &&
        recommendedLocalSearchModel != nil
    }
    func useRecommendedLocalSearch() {
        guard canUseRecommendedLocalSearch else { return }
        var next = settings
        next.search.provider = .ollama
        next.search.model = SearchConfiguration.defaultLocalModel
        if next != settings { settings = next }
        // A refused settings save must not turn a one-click setup into an
        // index running under an unpersisted choice. The normal setter keeps
        // its cancellation/controller behavior; validate the private file too.
        do {
            let snapshot = try LibrarySettingsSnapshot.capture(root: store.root)
            defer { snapshot.release() }
            guard snapshot.settings.search == next.search else {
                throw OSwindError.unavailable("The search selection was not saved. Resolve the settings error and try again.")
            }
        } catch {
            errorMessage = error.localizedDescription
            indexStatus = "Search setup could not save its selection."
            return
        }
        rebuildIndex()
    }
}

struct RecommendedSearchSetupView: View {
    @EnvironmentObject var app: AppModel
    private var library: LocalModelLibraryModel { app.localModels }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Recommended local search", systemImage: "sparkle.magnifyingglass")
                .font(.headline)
            Text("Qwen3 Embedding 0.6B adds meaning-based search using your local model server. Download once, then keep your index on this Mac. Used by Hybrid and Semantic search.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Check search server") { library.inspect(.search) }
                    .disabled(!library.canWork || library.busy)
                Button("Start local server") { library.select(.search); library.startServer() }
                    .disabled(!library.canWork || library.busy)
                if app.recommendedLocalSearchModel == nil {
                    Button("Download search model") {
                        library.select(.search)
                        library.pull(SearchConfiguration.defaultLocalModel)
                    }.disabled(!library.canWork || library.busy)
                } else {
                    Button("Use model and build index") { app.useRecommendedLocalSearch() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!app.canUseRecommendedLocalSearch)
                }
            }
            if let listing = library.listings[app.settings.search.endpoint] {
                Text(listing.status).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Check the server to find an installed model, or download it below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let work = library.download, work.endpoint == app.settings.search.endpoint,
               work.model == SearchConfiguration.defaultLocalModel {
                HStack {
                    if let value = work.progress?.fraction { ProgressView(value: value) }
                    else { ProgressView().controlSize(.small) }
                    Text(work.cancelling ? "Cancelling download…" : (work.progress?.status ?? "Connecting…"))
                        .font(.caption)
                    Button("Cancel download") { library.cancelDownload() }.disabled(work.cancelling)
                }
            }
            if let result = library.downloadResult, result.endpoint == app.settings.search.endpoint,
               result.model == SearchConfiguration.defaultLocalModel {
                Text(result.message).font(.caption).foregroundStyle(.secondary)
            }
            if let result = library.startResult, result.endpoint == app.settings.search.endpoint {
                Text("Last server action: " + result.message).font(.caption).foregroundStyle(.secondary)
            }
            if app.indexing && app.settings.search.provider == .ollama && app.settings.search.model == SearchConfiguration.defaultLocalModel {
                ProgressView(value: app.indexProgress)
                HStack {
                    Text(app.indexStatus).font(.caption).foregroundStyle(.secondary)
                    Button("Cancel indexing") { app.cancelIndexing() }
                }
            } else if app.settings.search.provider == .ollama && app.settings.search.model == SearchConfiguration.defaultLocalModel {
                Text(app.indexStatus).font(.caption).foregroundStyle(.secondary)
            }
            if LocalModelServer.binary() == nil {
                Link("Get the local runtime", destination: URL(string: "https://ollama.com/download")!)
                    .font(.caption)
            }
            Text("The model download is about 640 MB, depending on its published version, and needs additional working memory. Text search remains available while the index builds.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 6)
    }
}
