import SwiftUI

struct ModelFeed: View {
    let openStudio: () -> Void
    @EnvironmentObject private var store: CastingStore
    @State private var composer: ModelPost?
    @State private var pendingRemoval: ModelPost?
    @State private var error: String?

    var body: some View {
        List {
            if store.state.published == nil {
                Section {
                    Button(store.state.editions == nil ? "建立我的第一张模卡" : "继续编辑模卡", action: openStudio)
                }
            } else {
                Section {
                    NavigationLink("我的职业主页") { PortfolioHome(openStudio: openStudio) }
                }
            }

            Section {
                Button("发动态", systemImage: "square.and.pencil") { start(.update) }
                    .fontWeight(.semibold)
                Button("更新城市档期", systemImage: "calendar") { start(.availability) }
                Button("寻找拍摄", systemImage: "camera") { start(.casting) }
            }
            Section {
                if (store.state.posts ?? []).isEmpty {
                    ContentUnavailableView("还没有动态", systemImage: "text.bubble",
                                           description: Text("发一条动态，记录你接下来在哪里工作或想接什么拍摄。"))
                }
                ForEach(store.state.posts ?? []) { post in
                    ModelPostRow(post: post, onEdit: { composer = post }, onRemove: { pendingRemoval = post })
                }
            } header: {
                Text("最新动态")
            } footer: {
                Text("动态保存在本机。")
            }
        }
        .navigationTitle("首页")
        .sheet(item: $composer) { PostComposer(draft: $0).environmentObject(store) }
        .alert("删除这条动态？", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { post in
            Button("删除", role: .destructive) {
                do { try store.deletePost(post.id) }
                catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        }
        .alert("无法保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func start(_ kind: ModelPostKind) {
        let profile = store.state.published ?? store.state.draft
        composer = ModelPost(kind: kind, author: profile.name, city: profile.city)
    }
}

private struct ModelPostRow: View {
    let post: ModelPost
    let onEdit: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(post.author).font(.headline)
                    Text(post.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("编辑", systemImage: "pencil", action: onEdit)
                    Button("删除", systemImage: "trash", role: .destructive, action: onRemove)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("动态操作")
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
    @EnvironmentObject private var store: CastingStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: ModelPost
    @State private var error: String?

    private var includesDates: Binding<Bool> {
        Binding(get: { draft.availableFrom != nil }, set: { enabled in
            draft.availableFrom = enabled ? .now : nil
            draft.availableUntil = draft.availableFrom
        })
    }

    private var isEditing: Bool {
        store.state.posts?.contains(where: { $0.id == draft.id }) == true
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
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "保存" : "发布") {
                        do { try store.savePost(draft); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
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
