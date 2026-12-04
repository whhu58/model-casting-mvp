import ImageIO
import PhotosUI
import SwiftUI
import UIKit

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
                Text("连到同一社区的设备可以看到彼此发布的帖子。留空时展示本机动态。")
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
    var shared: FeedAPI.Page.Item? = nil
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
    @AppStorage("communityAvatar") private var avatar = ""
    @State private var composer: PostEditing?
    @State private var pendingRemoval: FeedEntry?
    @State private var remote: [FeedEntry] = []
    @State private var cursor: Int?
    @State private var loading = false
    @State private var status: String?

    private var api: FeedAPI? { FeedAPI(origin: origin) }

    private var entries: [FeedEntry] {
        let mine = (store.state.posts ?? []).map { FeedEntry(post: $0, source: "local", owned: true) }
        return (mine + remote).sorted { $0.post.createdAt > $1.post.createdAt }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                composerCard
                if let access {
                    ScrollView(.horizontal) {
                        HStack(spacing: 18) {
                            hubLink("收藏", icon: "bookmark", view: .saved, access: access)
                            hubLink("关注", icon: "person.badge.plus", view: .following, access: access)
                            hubLink("连接", icon: "person.2", view: .people, access: access)
                            hubLink("私发", icon: "envelope", view: .inbox, access: access)
                            hubLink("通知", icon: "bell", view: .notifications, access: access)
                            hubLink("内容设置", icon: "line.3.horizontal.decrease", view: .settings, access: access)
                        }.padding(.vertical, 6)
                    }.scrollIndicators(.hidden)
                }
                if store.state.published == nil {
                    Button(store.state.editions == nil ? "建立我的第一张模卡" : "继续编辑模卡", action: openStudio)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    NavigationLink("我的职业主页") { PortfolioHome() }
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
                        shared: entry.shared,
                        avatar: entry.shared?.avatar ?? (entry.owned ? avatar : nil),
                        refresh: { await load() },
                        label: entry.source == "local" && api != nil ? "本机动态" : nil,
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
                                              cardURL: attachCard ? publicCardLink ?? "" : "", avatar: avatar.isEmpty ? nil : avatar)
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
            let next = page.posts.map { FeedEntry(post: $0.post, source: "remote", owned: $0.owned, shared: $0) }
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
            let avatar: String?
            let reactions: [String: Int]?
            let reaction: String?
            let original: ModelPost?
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
        if let avatar = profile.avatar { publicFields["avatar"] = avatar }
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

    func manage(_ action: SocialAction, key: String) async throws {
        _ = try await send(social, method: "POST", key: key, body: JSONEncoder().encode(action))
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
    let shared: FeedAPI.Page.Item?
    let avatar: String?
    let refresh: () async -> Void
    @State private var actionSheet: SharePostSheet.Mode?
    @State private var actionError: String?
    @State private var acting = false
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
                            authorHeader
                        }.buttonStyle(.plain)
                    } else {
                        authorHeader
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
            PostPhotoStrip(photos: post.photos ?? [])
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
            if let original = shared?.original {
                VStack(alignment: .leading, spacing: 4) {
                    Text("转发自 " + original.author).font(.caption.weight(.semibold))
                    Text(original.message.isEmpty ? original.kind.rawValue : original.message).lineLimit(3)
                    PostPhotoStrip(photos: original.photos ?? [])
                    NavigationLink("查看原帖") {
                        if let social { SocialPostScreen(postID: original.id, title: original.author, access: social) }
                    }
                }
                .padding(10)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            }
            if let social {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        Menu {
                            ForEach(Reaction.allCases) { item in
                                Button(item.title, systemImage: item.icon) {
                                    Task { await act(SocialAction(action: "react", reaction: shared?.reaction == item.rawValue ? nil : item.rawValue), social: social) }
                                }
                            }
                        } label: {
                            let current = shared?.reaction.flatMap(Reaction.init(rawValue:))
                            let count = shared?.reactions?.values.reduce(0, +) ?? 0
                            Label((current?.title ?? "表态") + (count > 0 ? " \(count)" : ""), systemImage: current?.icon ?? "hand.thumbsup")
                        }
                        NavigationLink {
                            SocialPostScreen(postID: post.id, title: post.author, access: social)
                        } label: {
                            Label("评论", systemImage: "bubble")
                        }
                        Button("转发", systemImage: "arrow.2.squarepath") { actionSheet = .repost }
                        Button("私发", systemImage: "paperplane") { actionSheet = .send }
                        Button("收藏", systemImage: "bookmark") {
                            Task {
                                do {
                                    let details = try await social.api.details(post.id, key: social.key)
                                    await act(SocialAction(action: "save", enabled: !details.saved), social: social)
                                } catch { actionError = error.localizedDescription }
                            }
                        }
                        Menu {
                            Button("隐藏帖子", systemImage: "eye.slash") {
                                Task { await act(SocialAction(action: "hide"), social: social) }
                            }
                            if shared?.owned == false {
                                Button("屏蔽作者动态", systemImage: "person.slash") {
                                    Task { await act(SocialAction(action: "mute"), social: social) }
                                }
                                Button("举报", systemImage: "flag") { actionSheet = .report }
                            }
                        } label: { Image(systemName: "ellipsis").accessibilityLabel("内容管理") }
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                    .disabled(acting)
                    .padding(.vertical, 7)
                }.scrollIndicators(.hidden)
            }
            if post.kind != .update {
                NavigationLink("查看符合条件的机会") { OpportunitiesScreen(post: post) }
                    .font(.subheadline.weight(.medium))
            }
        }
        .padding(.vertical, 6)
        .sheet(item: $actionSheet) { mode in
            if let social {
                SharePostSheet(mode: mode, post: post, access: social, refresh: refresh)
            }
        }
        .alert("帖子操作", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好") { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private var authorHeader: some View {
        HStack {
            CommunityAvatar(name: post.author, encoded: avatar)
            Text(post.author).font(.headline)
        }
    }

    private func act(_ action: SocialAction, social: SocialAccess) async {
        guard !acting else { return }
        acting = true
        defer { acting = false }
        do {
            try await social.api.act(post.id, key: social.key, action: action)
            if action.action == "save" { actionError = action.enabled == true ? "已收藏。" : "已取消收藏。" }
            await refresh()
        } catch { actionError = error.localizedDescription }
    }
}

private struct PostComposer: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: ModelPost
    let isEditing: Bool
    let canLinkCard: Bool
    let onSave: (ModelPost, Bool) async throws -> Void
    @State private var attachCard = false
    @State private var selecting: [PhotosPickerItem] = []
    @State private var importingPhotos = false
    @State private var saving = false
    @State private var error: String?

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty, !importingPhotos else { return }
        importingPhotos = true
        defer { selecting = []; importingPhotos = false }
        var current = draft.photos ?? []
        var failed = false
        for item in items.prefix(3 - current.count) {
            if let data = try? await item.loadTransferable(type: Data.self),
               let photo = PostPhotoStrip.thumbnail(data) {
                current.append(photo)
            } else {
                failed = true
            }
        }
        draft.photos = current
        if failed { error = "部分照片无法读取或压缩，请重新选择。" }
    }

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
                Section("作品照片") {
                    let photos = draft.photos ?? []
                    PostPhotoStrip(photos: photos)
                    ForEach(photos.indices, id: \.self) { index in
                        Button("移除照片 \(index + 1)", role: .destructive) {
                            draft.photos?.remove(at: index)
                        }.disabled(importingPhotos)
                    }
                    if photos.count < 3 {
                        PhotosPicker("添加照片", selection: $selecting, maxSelectionCount: 3 - photos.count, matching: .images)
                            .disabled(importingPhotos)
                    }
                    if importingPhotos { ProgressView("正在处理照片…") }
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
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving || importingPhotos) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "保存" : "发布") {
                        Task {
                            saving = true
                            defer { saving = false }
                            do { try await onSave(draft, attachCard); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.disabled(saving || importingPhotos)
                }
            }
            .onChange(of: selecting) { _, items in Task { await importPhotos(items) } }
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
    let avatar: String?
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
    let relationship: String?
    let post: ModelPost?
    let replies: [SocialReply]
}

private struct SocialAction: Encodable {
    let action: String
    var enabled: Bool?
    var author: String?
    var message: String?
    var parent: Int?
    var reaction: String?
    var peer: String?
    var avatar: String?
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
                    HStack {
                        CommunityAvatar(name: details.profile.name, encoded: details.profile.avatar, size: 60)
                        Text(details.profile.name).font(.title2.weight(.semibold))
                    }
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
                    if !details.own {
                        if let state = details.relationship {
                            Text(state == "connected" ? "已连接" : state == "incoming" ? "对方已邀请你 · 在「连接」中处理" : "连接邀请已发送")
                                .foregroundStyle(.secondary)
                        } else {
                            Button("请求连接") { Task { await apply(SocialAction(action: "connect", author: author.cleaned)) } }
                        }
                    }
                    Button(details.saved ? "取消收藏" : "收藏帖子") {
                        Task { await apply(SocialAction(action: "save", enabled: !details.saved)) }
                    }
                }
                if let current = details.post {
                    Section("帖子") {
                        Text(current.message.isEmpty ? current.kind.rawValue : current.message)
                        PostPhotoStrip(photos: current.photos ?? [])
                        if !current.city.isEmpty { Label(current.city, systemImage: "location") }
                        if let rate = current.formattedRate { Text(rate) }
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
        case saved, following, notifications, people, inbox, settings
        var title: String {
            switch self {
            case .saved: "收藏的帖子"
            case .following: "关注动态"
            case .notifications: "互动通知"
            case .people: "职业连接"
            case .inbox: "私发帖子"
            case .settings: "内容设置"
            }
        }
        var empty: String {
            switch self {
            case .saved: "还没有收藏帖子。"
            case .following: "关注作者后，他们的动态会出现在这里。"
            case .notifications: "新的评论和回复会出现在这里。"
            case .people: "还没有连接或邀请。"
            case .inbox: "还没有私发的帖子。"
            case .settings: "没有已隐藏的帖子或屏蔽的作者。"
            }
        }
    }

    let kind: Kind
    let access: SocialAccess
    @State private var items: [FeedAPI.Page.Item] = []
    @State private var notices: [SocialNotice] = []
    @State private var people: [SocialPerson] = []
    @State private var inbox: [DirectPost] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.secondary) }
            else if loading { ProgressView() }
            else if items.isEmpty && notices.isEmpty && people.isEmpty && inbox.isEmpty { Text(kind.empty).foregroundStyle(.secondary) }
            ForEach(people) { person in
                VStack(alignment: .leading, spacing: 8) {
                    Text(person.name).font(.headline)
                    if kind == .settings {
                        Button("恢复该作者动态") { Task { await manage("unmute", person) } }
                    } else {
                        Text(person.state == "connected" ? "已连接" : person.state == "incoming" ? "收到邀请" : "等待确认")
                            .foregroundStyle(.secondary)
                        HStack {
                            if person.state == "incoming" {
                                Button("接受连接") { Task { await manage("accept", person) } }.buttonStyle(.borderless)
                            }
                            Button(person.state == "connected" ? "解除连接" : "移除邀请", role: .destructive) {
                                Task { await manage("disconnect", person) }
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            ForEach(inbox) { item in
                NavigationLink {
                    SocialPostScreen(postID: item.postID, title: item.author, access: access)
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.outgoing ? "发给 " + item.author : item.author + " 私发了帖子").font(.headline)
                        if !item.message.isEmpty { Text(item.message) }
                    }
                }
            }
            ForEach(items, id: \.post.id) { item in
                if kind == .settings {
                    Button("恢复帖子 · " + item.post.author) {
                        Task {
                            do {
                                try await access.api.act(item.post.id, key: access.key, action: SocialAction(action: "unhide"))
                                await load()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                } else {
                    NavigationLink {
                        SocialPostScreen(postID: item.post.id, title: item.post.author, access: access)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.post.author).font(.headline)
                            Text(item.post.message.isEmpty ? item.post.kind.rawValue : item.post.message).lineLimit(2)
                        }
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

    private func manage(_ action: String, _ person: SocialPerson) async {
        do {
            try await access.api.manage(SocialAction(action: action, peer: person.id), key: access.key)
            await load()
        } catch { self.error = error.localizedDescription }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            if kind == .notifications {
                notices = try await access.api.collection([SocialNotice].self, view: kind.rawValue, key: access.key)
            } else if kind == .people {
                people = try await access.api.collection([SocialPerson].self, view: "people", key: access.key)
            } else if kind == .inbox {
                inbox = try await access.api.collection([DirectPost].self, view: "inbox", key: access.key)
            } else if kind == .settings {
                people = try await access.api.collection([SocialPerson].self, view: "muted", key: access.key)
                items = try await access.api.collection([FeedAPI.Page.Item].self, view: "hidden", key: access.key)
            } else {
                items = try await access.api.collection([FeedAPI.Page.Item].self, view: kind.rawValue, key: access.key)
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private enum Reaction: String, CaseIterable, Identifiable {
    case like, celebrate, support
    var id: Self { self }
    var title: String {
        switch self {
        case .like: "点赞"
        case .celebrate: "庆祝"
        case .support: "支持"
        }
    }
    var icon: String {
        switch self {
        case .like: "hand.thumbsup"
        case .celebrate: "party.popper"
        case .support: "heart"
        }
    }
}

private struct SocialPerson: Identifiable, Decodable {
    let id: String
    let name: String
    let state: String
}

private struct DirectPost: Identifiable, Decodable {
    let id: Int
    let author: String
    let outgoing: Bool
    let postID: UUID
    let message: String
}

struct CommunityAvatar: View {
    let name: String
    let encoded: String?
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let encoded, let bytes = Data(base64Encoded: encoded), let image = UIImage(data: bytes) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle().fill(Color.accentColor.opacity(0.14))
                    Text(name.cleaned.first.map { String($0).uppercased() } ?? "我")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.tint)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct CommunityAvatarEditor: View {
    @EnvironmentObject private var store: CastingStore
    @AppStorage("communityAvatar") private var avatar = ""
    @AppStorage("communityFeedOrigin") private var origin = ""
    @AppStorage("communityDeviceKey") private var key = ""
    @State private var selection: PhotosPickerItem?
    @State private var error: String?
    @State private var saving = false

    private var name: String { (store.state.published ?? store.state.draft).name }

    var body: some View {
        Form {
            CommunityAvatar(name: name, encoded: avatar, size: 82)
                .frame(maxWidth: .infinity)
            PhotosPicker("从相册选择头像", selection: $selection, matching: .images)
            if !avatar.isEmpty {
                Button("移除头像", role: .destructive) { Task { await save("") } }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
        }
        .disabled(saving)
        .navigationTitle("头像")
        .onChange(of: selection) { _, item in
            guard let item else { return }
            Task {
                guard let bytes = try? await item.loadTransferable(type: Data.self),
                      let photo = UIImage(data: bytes), photo.size.width > 0, photo.size.height > 0 else {
                    error = "无法读取这张照片。"
                    selection = nil
                    return
                }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let size = CGSize(width: 80, height: 80)
                let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    let zoom = max(size.width / photo.size.width, size.height / photo.size.height)
                    let w = photo.size.width * zoom
                    let h = photo.size.height * zoom
                    photo.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
                }
                if let data = image.jpegData(compressionQuality: 0.55) { await save(data.base64EncodedString()) }
                selection = nil
            }
        }
    }

    private func save(_ value: String) async {
        saving = true
        defer { saving = false }
        do {
            if let api = FeedAPI(origin: origin) {
                if key.isEmpty {
                    key = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
                }
                try await api.manage(SocialAction(action: "avatar", author: name, avatar: value), key: key)
            }
            avatar = value
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct SharePostSheet: View {
    enum Mode: String, Identifiable {
        case repost = "转发帖子"
        case send = "私发给连接"
        case report = "举报帖子"
        var id: Self { self }
    }

    let mode: Mode
    let post: ModelPost
    let access: SocialAccess
    let refresh: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var message = ""
    @State private var reason = "垃圾内容"
    @State private var peer = ""
    @State private var people: [SocialPerson] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if mode == .report {
                    Picker("举报原因", selection: $reason) {
                        ForEach(["垃圾内容", "骚扰", "虚假信息", "其他"], id: \.self) { Text($0) }
                    }
                    Text("提交后，这条帖子会从你的首页隐藏。").foregroundStyle(.secondary)
                } else {
                    if mode == .repost { TextField("发布姓名", text: $name) }
                    if mode == .send {
                        Picker("收件人", selection: $peer) {
                            Text("选择一位已连接的用户").tag("")
                            ForEach(people) { Text($0.name).tag($0.id) }
                        }
                        if people.isEmpty { Text("完成双向连接后可私发帖子。").foregroundStyle(.secondary) }
                    }
                    TextField("附言（选填）", text: $message, axis: .vertical)
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .navigationTitle(mode.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") { Task { await submit() } }
                        .disabled(busy || (mode == .send && peer.isEmpty) || (mode == .repost && name.cleaned.isEmpty))
                }
            }
            .task {
                name = access.author
                if mode == .send {
                    do {
                        people = try await access.api.collection([SocialPerson].self, view: "people", key: access.key)
                            .filter { $0.state == "connected" }
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        let action: SocialAction
        switch mode {
        case .repost: action = SocialAction(action: "repost", author: name.cleaned, message: message)
        case .send: action = SocialAction(action: "send", message: message, peer: peer)
        case .report: action = SocialAction(action: "report", message: reason)
        }
        do {
            try await access.api.act(post.id, key: access.key, action: action)
            await refresh()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}


private struct PostPhotoStrip: View {
    let photos: [Data]

    var body: some View {
        if photos.count == 1, let picture = UIImage(data: photos[0]) {
            Image(uiImage: picture).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 420)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("帖子照片")
        } else if !photos.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(photos.indices, id: \.self) { index in
                        if let picture = UIImage(data: photos[index]) {
                            Image(uiImage: picture).resizable().scaledToFit()
                                .frame(width: 225, height: 280)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityLabel("照片 \(index + 1)")
                        }
                    }
                }
            }
        }
    }

    static func thumbnail(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 720
              ] as CFDictionary) else { return nil }
        let photo = UIImage(cgImage: image)
        let qualities: [CGFloat] = [0.76, 0.60, 0.42, 0.28]
        for quality in qualities {
            if let jpeg = photo.jpegData(compressionQuality: quality), jpeg.count <= 100_000 { return jpeg }
        }
        return nil
    }
}
