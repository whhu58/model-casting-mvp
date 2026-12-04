import SwiftUI

struct ModelFeed: View {
    let openStudio: () -> Void
    @AppStorage("communityFeedOrigin") private var origin = ""
    @State private var showSettings = false

    var body: some View {
        FeedTimeline(openStudio: openStudio, origin: origin)
            .id(origin)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("社区连接", systemImage: "antenna.radiowaves.left.and.right") { showSettings = true }
                        .labelStyle(.iconOnly)
                }
            }
            .sheet(isPresented: $showSettings) {
                FeedConnection(origin: $origin)
            }
    }
}

private struct FeedConnection: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var origin: String
    @State private var address = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("社区 HTTPS 地址", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("连到同一社区的设备可以看到彼此发布的帖子。留空时展示本机和示例动态。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("社区连接")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { origin = address.cleaned; dismiss() }
                        .disabled(!address.cleaned.isEmpty && FeedAPI(origin: address.cleaned) == nil)
                }
            }
            .onAppear { address = origin }
        }
    }
}

private struct FeedEntry: Identifiable {
    let post: ModelPost
    let source: String
    let owned: Bool
    var id: String { source + post.id.uuidString }
}

private struct PostEditing: Identifiable {
    let post: ModelPost
    let intent: Intent
    var id: UUID { post.id }

    enum Intent {
        case local, remote
    }
}

private struct FeedTimeline: View {
    let openStudio: () -> Void
    let origin: String
    @EnvironmentObject private var store: CastingStore
    @AppStorage("communityDeviceKey") private var deviceKey = ""
    @State private var composer: PostEditing?
    @State private var pendingRemoval: FeedEntry?
    @State private var remote: [FeedEntry] = []
    @State private var cursor: Int?
    @State private var loading = false
    @State private var status: String?

    private var api: FeedAPI? { FeedAPI(origin: origin) }

    private var entries: [FeedEntry] {
        let mine = (store.state.posts ?? []).map { FeedEntry(post: $0, source: "local", owned: true) }
        return api == nil
            ? (mine + Self.examples).sorted { $0.post.createdAt > $1.post.createdAt }
            : mine + remote
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                composerCard
                if store.state.published == nil {
                    Button(store.state.editions == nil ? "建立我的第一张模卡" : "继续编辑模卡", action: openStudio)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    NavigationLink("我的职业主页") { PortfolioHome(openStudio: openStudio) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let status {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
                if entries.isEmpty && !loading {
                    ContentUnavailableView("还没有社区动态", systemImage: "text.bubble")
                }
                ForEach(entries) { entry in
                    ModelPostRow(
                        post: entry.post,
                        label: entry.source == "demo" ? "示例动态" : entry.source == "local" ? "本机动态" : nil,
                        onEdit: entry.owned ? { composer = PostEditing(post: entry.post, intent: entry.source == "local" ? .local : .remote) } : nil,
                        onRemove: entry.owned ? { pendingRemoval = entry } : nil
                    )
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 20))
                }
                if loading { ProgressView().padding() }
                if let cursor, !loading {
                    Button("加载更多动态") { Task { await load(before: cursor) } }
                        .padding()
                }
            }
            .padding()
            .frame(maxWidth: 610)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("首页")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $composer) { editing in
            PostComposer(draft: editing.post, isEditing: entries.contains { $0.post.id == editing.id }) { draft in
                if editing.intent == .remote, let api {
                    try await api.save(draft.checked(), key: key())
                    await load()
                } else {
                    try store.savePost(draft)
                }
            }
        }
        .alert("删除这条动态？", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { entry in
            Button("删除", role: .destructive) { Task { await remove(entry) } }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        }
    }

    private var composerCard: some View {
        VStack(spacing: 14) {
            Button {
                start(.update)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.pencil").font(.title3)
                    Text("Start a post").font(.headline)
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }
                .padding(14)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            HStack {
                shortcut("发动态", icon: "text.bubble", kind: .update)
                shortcut("更新城市档期", icon: "calendar", kind: .availability)
                shortcut("寻找拍摄", icon: "camera", kind: .casting)
            }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 20))
    }

    private func shortcut(_ title: String, icon: String, kind: ModelPostKind) -> some View {
        Button { start(kind) } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.body)
                Text(title).font(.caption.weight(.medium)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.plain)
    }

    private func start(_ kind: ModelPostKind) {
        let profile = store.state.published ?? store.state.draft
        composer = PostEditing(post: ModelPost(kind: kind, author: profile.name, city: profile.city),
                               intent: api == nil ? .local : .remote)
    }

    private func key() -> String {
        if deviceKey.isEmpty {
            deviceKey = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
        }
        return deviceKey
    }

    private func load(before: Int? = nil) async {
        guard let api, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await api.list(before: before, key: key())
            let next = page.posts.map { FeedEntry(post: $0.post, source: "remote", owned: $0.owned) }
            if before == nil { remote = next }
            else { remote += next }
            cursor = page.next
            status = nil
        } catch {
            if !Task.isCancelled { status = "无法刷新社区动态。下拉重试。" }
        }
    }

    private func remove(_ entry: FeedEntry) async {
        do {
            if entry.source == "remote", let api {
                try await api.delete(entry.post.id, key: key())
                remote.removeAll { $0.id == entry.id }
            } else {
                try store.deletePost(entry.post.id)
            }
            status = nil
        } catch { status = "删除失败，请重试。" }
    }

    private static let examples = [
        ModelPost(kind: .availability, author: "Mina Chen", message: "这周在纽约，可约试装和半日拍摄。", city: "New York",
                  createdAt: .now.addingTimeInterval(-3600)),
        ModelPost(kind: .casting, author: "Alex Rivera", message: "正在安排下一个品牌项目，偏好棚拍和产品展示。",
                  city: "Boston", categories: [.ecommerce, .campaign], amount: "650", createdAt: .now.addingTimeInterval(-10800)),
        ModelPost(kind: .update, author: "Jules Lin", message: "刚完成一组运动服饰 Lookbook，最有意思的是用连续动作展示面料。",
                  createdAt: .now.addingTimeInterval(-21600))
    ].map { FeedEntry(post: $0, source: "demo", owned: false) }
}

private struct FeedAPI {
    let endpoint: URL

    init?(origin: String) {
        guard let url = URL(string: origin), let host = url.host,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        endpoint = url.appendingPathComponent("feed")
    }

    struct Page: Decodable {
        struct Item: Decodable {
            let post: ModelPost
            let owned: Bool
        }
        let posts: [Item]
        let next: Int?
    }

    func list(before: Int?, key: String) async throws -> Page {
        var url = endpoint
        if let before {
            url = endpoint.appending(queryItems: [URLQueryItem(name: "before", value: String(before))])
        }
        return try JSONDecoder().decode(Page.self, from: await send(url, method: "GET", key: key))
    }

    func save(_ post: ModelPost, key: String) async throws {
        _ = try await send(endpoint, method: "POST", key: key, body: JSONEncoder().encode(post))
    }

    func delete(_ id: UUID, key: String) async throws {
        _ = try await send(endpoint.appendingPathComponent(id.uuidString), method: "DELETE", key: key)
    }

    private func send(_ url: URL, method: String, key: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw CastingError("社区服务没有接受请求，请检查连接后重试。")
        }
        return data
    }
}

private struct ModelPostRow: View {
    let post: ModelPost
    let label: String?
    let onEdit: (() -> Void)?
    let onRemove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(post.author).font(.headline)
                    Text(post.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let label {
                    Text(label).font(.caption).foregroundStyle(.secondary)
                }
                if let onEdit, let onRemove {
                    Menu {
                        Button("编辑", systemImage: "pencil", action: onEdit)
                        Button("删除", systemImage: "trash", role: .destructive, action: onRemove)
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("动态操作")
                    }
                }
            }
            Text(post.kind.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.tint)
            if !post.message.isEmpty { Text(post.message) }
            if !post.city.isEmpty { Label(post.city, systemImage: "location").font(.subheadline) }
            if let start = post.availableFrom, let end = post.availableUntil {
                Label("\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar")
                    .font(.subheadline)
            }
            if !post.categories.isEmpty {
                Text(PortfolioCategory.allCases.filter { post.categories.contains($0) }.map(\.rawValue).joined(separator: " · "))
                    .font(.subheadline)
            }
            if let rate = post.formattedRate { Label("意向报价 \(rate)", systemImage: "banknote").font(.subheadline) }
            if post.kind != .update {
                NavigationLink("查看符合条件的机会") { OpportunitiesScreen(post: post) }
                    .font(.subheadline.weight(.medium))
            }
        }
        .padding(.vertical, 6)
    }
}

private struct PostComposer: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: ModelPost
    let isEditing: Bool
    let onSave: (ModelPost) async throws -> Void
    @State private var saving = false
    @State private var error: String?

    private var includesDates: Binding<Bool> {
        Binding(get: { draft.availableFrom != nil }, set: { enabled in
            draft.availableFrom = enabled ? .now : nil
            draft.availableUntil = draft.availableFrom
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("动态类型", selection: $draft.kind) {
                        ForEach(ModelPostKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    TextField("发布姓名", text: $draft.author)
                    TextField(draft.kind == .update ? "想分享什么？" : "补充说明（选填）", text: $draft.message, axis: .vertical)
                        .lineLimit(3...8)
                }
                if draft.kind != .update {
                    Section("城市与档期") {
                        TextField("近期活动城市", text: $draft.city)
                        Toggle("填写可拍日期", isOn: includesDates)
                        if includesDates.wrappedValue {
                            DatePicker("开始", selection: Binding(get: { draft.availableFrom ?? .now }, set: { draft.availableFrom = $0 }),
                                       displayedComponents: .date)
                            DatePicker("结束", selection: Binding(get: { draft.availableUntil ?? .now }, set: { draft.availableUntil = $0 }),
                                       displayedComponents: .date)
                        }
                    }
                }
                if draft.kind == .casting {
                    Section("意向拍摄类型（可多选）") {
                        ForEach(PortfolioCategory.allCases) { kind in
                            Toggle(kind.rawValue, isOn: Binding(
                                get: { draft.categories.contains(kind) },
                                set: { if $0 { draft.categories.insert(kind) } else { draft.categories.remove(kind) } }
                            ))
                        }
                    }
                    Section("意向报价（选填）") {
                        TextField("金额", text: $draft.amount).keyboardType(.decimalPad)
                        Picker("币种", selection: $draft.currency) {
                            ForEach(Currency.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Picker("计价单位", selection: $draft.rateUnit) {
                            ForEach(RateUnit.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
            }
            .navigationTitle(isEditing ? "编辑动态" : "发布动态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "保存" : "发布") {
                        Task {
                            saving = true
                            defer { saving = false }
                            do { try await onSave(draft); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.disabled(saving)
                }
            }
            .alert("请检查动态", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
    }
}
