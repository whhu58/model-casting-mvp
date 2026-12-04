import SwiftUI

@main
struct ModelCastingApp: App {
    @StateObject private var store = CastingStore()

    var body: some Scene {
        WindowGroup {
            WorkspaceRoot()
            .tint(Color(red: 0.42, green: 0.19, blue: 0.16))
            .environmentObject(store)
        }
    }
}

private struct WorkspaceRoot: View {
    @AppStorage("casting.publisherWorkspace") private var publisher = false
    @State private var tab = 0

    var body: some View {
        if publisher {
            NavigationStack {
                RecruiterScreen()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("返回模特端") { tab = 0; publisher = false }
                        }
                    }
            }
        } else {
            TabView(selection: $tab) {
                NavigationStack {
                    ModelFeed(openStudio: { tab = 2 })
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Menu {
                                    Button("进入招聘工作台") { publisher = true }
                                } label: {
                                    Label("切换工作区", systemImage: "person.crop.circle")
                                }
                            }
                        }
                }.tabItem { Label("首页", systemImage: "rectangle.grid.1x2") }.tag(0)
                NavigationStack { OpportunitiesScreen() }
                    .tabItem { Label("机会", systemImage: "rectangle.stack") }.tag(1)
                NavigationStack { PortfolioScreen() }
                    .tabItem { Label("我的模卡", systemImage: "person.crop.rectangle") }.tag(2)
            }
        }
    }
}

@MainActor
final class CastingStore: ObservableObject {
    @Published private(set) var state: CastingState
    @Published private(set) var loadError: String?
    private let file: URL

    init() {
        file = URL.applicationSupportDirectory.appending(path: "ModelCasting/state.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                state = try JSONDecoder().decode(CastingState.self, from: Data(contentsOf: file))
            } catch {
                state = CastingState()
                loadError = "无法读取本机资料。保存已暂停，以保留原有数据。"
            }
        } else {
            state = CastingState()
        }
    }

    func saveStudio(_ profile: ModelProfile, editions: [CardEdition], active: UUID, release: ModelProfile?) throws {
        try changeState { state in
            state.draft = profile
            state.editions = editions
            state.activeEdition = active
            if let release {
                state.published = release
                var releases = state.releases ?? [:]
                releases[active] = release
                state.releases = releases
            }
        }
    }

    func savePost(_ draft: ModelPost) throws {
        let post = try draft.checked()
        try changeState { state in
            var posts = state.posts ?? []
            if let index = posts.firstIndex(where: { $0.id == post.id }) {
                posts[index] = post
            } else {
                posts.insert(post, at: 0)
            }
            state.posts = posts
        }
    }

    func deletePost(_ id: UUID) throws {
        try changeState { $0.posts?.removeAll { $0.id == id } }
    }

    func savePreferences(_ preferences: CastingPreferences) throws {
        try changeState { $0.castingPreferences = preferences }
    }

    func publishCasting(_ casting: Casting) throws {
        try changeState { state in
            if let error = casting.publicationError { throw CastingError(error) }
            state.castings.insert(casting, at: 0)
        }
    }

    func closeCasting(_ id: UUID) throws {
        try changeState { state in
            guard let index = state.castings.firstIndex(where: { $0.id == id }) else { return }
            state.castings[index].closed = true
        }
    }

    func apply(castingID: UUID, editionID: UUID?, projectID: UUID?, answer: String, note: String) throws {
        try changeState { state in
            try state.apply(castingID: castingID, editionID: editionID, projectID: projectID, answer: answer, note: note)
        }
    }

    private func changeState(_ update: (inout CastingState) throws -> Void) throws {
        if let loadError { throw CastingError(loadError) }
        var next = state
        try update(&next)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        } catch {
            throw CastingError("无法保存资料，请确认设备仍有可用空间并重试。")
        }
        state = next
    }
}
