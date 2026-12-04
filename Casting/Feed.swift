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
                if let access {
                    HStack(spacing: 16) {
                        hubLink("收藏", icon: "bookmark", view: .saved, access: access)
                        hubLink("关注", icon: "person.badge.plus", view: .following, access: access)
                        hubLink("通知", icon: "bell", view: .notifications, access: access)
                    }
                }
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
                        social: entry.source == "remote" ? access : nil,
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
            PostComposer(draft: editing.post, isEditing: entries.contains { $0.post.id == editing.id },
                         canLinkCard: editing.intent == .remote && publicCardLink != nil) { draft, attachCard in
                if editing.intent == .remote, let api {
                    let profile = FeedProfile(name: draft.author.cleaned, city: store.state.published?.city ?? "",
                                              bio: store.state.published?.bio ?? "",
                                              cardURL: attachCard ? publicCardLink ?? "" : "")
                    try await api.save(draft.checked(), profile: profile, key: key())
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

    private var access: SocialAccess? {
        guard let api, !deviceKey.isEmpty else { return nil }
        return SocialAccess(api: api, key: deviceKey, author: (store.state.published ?? store.state.draft).name)
    }

    private var publicCardLink: String? {
        guard let date = store.state.published?.issued else { return nil }
        let key = "PublishedCard." + String(date.timeIntervalSince1970.bitPattern)
        return UserDefaults.standard.url(forKey: key)?.absoluteString
    }

    private func hubLink(_ title: String, icon: String, view: SocialHub.Kind, access: SocialAccess) -> some View {
        NavigationLink {
            SocialHub(kind: view, access: access)
        } label: {
            Label(title, systemImage: icon).font(.subheadline.weight(.medium))
        }
        .frame(maxWidth: .infinity)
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

    func save(_ post: ModelPost, profile: FeedProfile, key: String) async throws {
        let bytes = try JSONEncoder().encode(post)
        guard var payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw CastingError("无法生成动态。")
        }
        var publicFields = ["name": profile.name, "city": profile.city, "bio": profile.bio]
        if !profile.cardURL.isEmpty { publicFields["cardURL"] = profile.cardURL }
        payload["profile"] = publicFields
        _ = try await send(endpoint, method: "POST", key: key, body: JSONSerialization.data(withJSONObject: payload))
    }

    private var social: URL { endpoint.deletingLastPathComponent().appendingPathComponent("social") }

    func details(_ id: UUID, key: String) async throws -> SocialDetails {
        let data = try await send(social.appendingPathComponent(id.uuidString), method: "GET", key: key)
        return try JSONDecoder().decode(SocialDetails.self, from: data)
    }

    func collection<T: Decodable>(_ type: T.Type, view: String, key: String) async throws -> T {
        let url = social.appending(queryItems: [URLQueryItem(name: "view", value: view)])
        return try JSONDecoder().decode(type, from: await send(url, method: "GET", key: key))
    }

    func act(_ id: UUID, key: String, action: SocialAction) async throws {
        _ = try await send(social.appendingPathComponent(id.uuidString), method: "POST", key: key,
                           body: JSONEncoder().encode(action))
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
    let social: SocialAccess?
    let label: String?
    let onEdit: (() -> Void)?
    let onRemove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    if let social {
                        NavigationLink {
                            SocialPostScreen(postID: post.id, title: post.author, access: social)
                        } label: {
                            Label(post.author, systemImage: "person.crop.circle").font(.headline)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(post.author).font(.headline)
                    }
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
            if let social {
                NavigationLink {
                    SocialPostScreen(postID: post.id, title: post.author, access: social)
                } label: {
                    Label("评论与收藏", systemImage: "bubble.left.and.text.bubble.right")
                }
                .font(.subheadline)
            }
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
    let canLinkCard: Bool
    let onSave: (ModelPost, Bool) async throws -> Void
    @State private var attachCard = false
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
                if canLinkCard {
                    Toggle("在作者主页展示已公开的模卡链接", isOn: $attachCard)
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
                            do { try await onSave(draft, attachCard); dismiss() }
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

private struct FeedProfile: Codable {
    let name: String
    let city: String
    let bio: String
    let cardURL: String
}

private struct SocialAccess {
    let api: FeedAPI
    let key: String
    let author: String
}

private struct SocialReply: Identifiable, Decodable {
    let id: Int
    let author: String
    let message: String
    let parent: Int?
}

private struct SocialDetails: Decodable {
    let profile: FeedProfile
    let own: Bool
    let saved: Bool
    let following: Bool
    let replies: [SocialReply]
}

private struct SocialAction: Encodable {
    let action: String
    var enabled: Bool?
    var author: String?
    var message: String?
    var parent: Int?
}

private struct SocialNotice: Identifiable, Decodable {
    let id: Int
    let postID: UUID
    let author: String
    let message: String
}

private struct SocialPostScreen: View {
    let postID: UUID
    let title: String
    let access: SocialAccess
    @State private var details: SocialDetails?
    @State private var author = ""
    @State private var message = ""
    @State private var parent: SocialReply?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        List {
            if let details {
                Section("作者主页") {
                    Text(details.profile.name).font(.title2.weight(.semibold))
                    if !details.profile.city.isEmpty { Text(details.profile.city).foregroundStyle(.secondary) }
                    if !details.profile.bio.isEmpty { Text(details.profile.bio) }
                    if let url = URL(string: details.profile.cardURL), ["http", "https"].contains(url.scheme ?? "") {
                        Link("查看公开模卡", destination: url)
                    }
                    if !details.own {
                        Button(details.following ? "取消关注" : "关注作者") {
                            Task { await apply(SocialAction(action: "follow", enabled: !details.following)) }
                        }
                    }
                    Button(details.saved ? "取消收藏" : "收藏帖子") {
                        Task { await apply(SocialAction(action: "save", enabled: !details.saved)) }
                    }
                }
                Section("公开评论") {
                    if details.replies.isEmpty { Text("还没有评论。").foregroundStyle(.secondary) }
                    ForEach(details.replies) { reply in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(reply.author).font(.headline)
                            if let target = reply.parent {
                                let name = details.replies.first { $0.id == target }?.author ?? "早前的评论"
                                Text("回复 " + name).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(reply.message)
                            Button("回复") { parent = reply }.font(.caption).buttonStyle(.borderless)
                        }
                    }
                }
                Section(parent.map { "回复 " + $0.author } ?? "添加评论") {
                    if parent != nil { Button("取消回复") { parent = nil } }
                    TextField("回复姓名", text: $author)
                    TextField("评论正文", text: $message, axis: .vertical)
                    Button("发布评论") {
                        Task { await apply(SocialAction(action: "reply", author: author.cleaned,
                                                        message: message.cleaned, parent: parent?.id)) }
                    }.disabled(author.cleaned.isEmpty || message.cleaned.isEmpty)
                }
            }
            if let error {
                Text(error).foregroundStyle(.secondary)
                Button("重试加载") { Task { await load() } }
            } else if details == nil {
                ProgressView()
            }
        }
        .disabled(busy)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            author = access.author
            await load()
        }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            details = try await access.api.details(postID, key: access.key)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func apply(_ action: SocialAction) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await access.api.act(postID, key: access.key, action: action)
            if action.action == "reply" { message = ""; parent = nil }
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

private struct SocialHub: View {
    enum Kind: String {
        case saved, following, notifications
        var title: String {
            switch self {
            case .saved: "收藏的帖子"
            case .following: "关注动态"
            case .notifications: "互动通知"
            }
        }
        var empty: String {
            switch self {
            case .saved: "还没有收藏帖子。"
            case .following: "关注作者后，他们的动态会出现在这里。"
            case .notifications: "新的评论和回复会出现在这里。"
            }
        }
    }

    let kind: Kind
    let access: SocialAccess
    @State private var items: [FeedAPI.Page.Item] = []
    @State private var notices: [SocialNotice] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.secondary) }
            else if loading { ProgressView() }
            else if items.isEmpty && notices.isEmpty { Text(kind.empty).foregroundStyle(.secondary) }
            ForEach(items, id: \.post.id) { item in
                NavigationLink {
                    SocialPostScreen(postID: item.post.id, title: item.post.author, access: access)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.post.author).font(.headline)
                        Text(item.post.message.isEmpty ? item.post.kind.rawValue : item.post.message).lineLimit(2)
                    }
                }
            }
            ForEach(notices) { notice in
                NavigationLink {
                    SocialPostScreen(postID: notice.postID, title: "评论与回复", access: access)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(notice.author + " 留下了评论").font(.headline)
                        Text(notice.message).lineLimit(2)
                    }
                }
            }
        }
        .navigationTitle(kind.title)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            if kind == .notifications {
                notices = try await access.api.collection([SocialNotice].self, view: kind.rawValue, key: access.key)
            } else {
                items = try await access.api.collection([FeedAPI.Page.Item].self, view: kind.rawValue, key: access.key)
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
