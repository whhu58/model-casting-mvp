import SwiftUI

struct OpportunitiesScreen: View {
    @EnvironmentObject private var store: CastingStore
    @State private var city: String
    @State private var matchPost: Bool
    private let post: ModelPost?
    @State private var editingPreferences = false

    private var preferences: CastingPreferences { store.state.castingPreferences ?? CastingPreferences() }

    private var preferenceMatches: [Casting] {
        store.state.castings.filter { $0.acceptsApplications && preferences.matches($0) }
    }

    private var profileMatches: [Casting] {
        guard let profile = store.state.published else { return [] }
        return store.state.castings.filter { $0.acceptsApplications && !profile.castingMatchReasons($0).isEmpty }
            .sorted { profile.castingMatchReasons($0).count > profile.castingMatchReasons($1).count }
    }

    init(post: ModelPost? = nil) {
        self.post = post
        _city = State(initialValue: post?.city ?? "")
        _matchPost = State(initialValue: post != nil)
    }
    @State private var paidOnly = false
    @State private var category: PortfolioCategory?

    private var castings: [Casting] {
        store.state.castings.filter {
            $0.acceptsApplications &&
            (!matchPost || post?.matches($0) != false) &&
            (!paidOnly || $0.compensation == .paid) &&
            (category == nil || $0.category == category) &&
            (city.cleaned.isEmpty || $0.city.localizedCaseInsensitiveContains(city.cleaned))
        }
    }

    var body: some View {
        List {
            if post == nil && city.cleaned.isEmpty && !paidOnly && category == nil {
                Section("按你的偏好推荐") {
                    Button("设置接拍偏好", systemImage: "slider.horizontal.3") { editingPreferences = true }
                    if preferences.isSet && preferenceMatches.isEmpty {
                        Text("暂无符合偏好的开放机会。").foregroundStyle(.secondary)
                    }
                    recommendationRows(preferenceMatches, profile: nil)
                }
                Section("与你的模卡匹配") {
                    if store.state.published == nil {
                        Text("发布模卡后，会按公开作品类型和常驻城市推荐机会。").foregroundStyle(.secondary)
                    } else if profileMatches.isEmpty {
                        Text("暂无与公开作品类型或城市匹配的开放机会。").foregroundStyle(.secondary)
                    }
                    recommendationRows(profileMatches, profile: store.state.published)
                }
            }
            Section {
                if post != nil { Toggle("按动态的档期与类型筛选", isOn: $matchPost) }
                Toggle("仅付费项目", isOn: $paidOnly)
                Picker("项目类型", selection: $category) {
                    Text("全部").tag(nil as PortfolioCategory?)
                    ForEach(PortfolioCategory.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }
            }
            Section("开放申请") {
                if castings.isEmpty {
                    ContentUnavailableView("没有符合条件的机会", systemImage: "rectangle.stack")
                }
                ForEach(castings) { casting in
                    NavigationLink {
                        CastingDetailScreen(castingID: casting.id)
                    } label: {
                        CastingRow(casting: casting)
                    }
                }
            }
        }
        .searchable(text: $city, prompt: "按城市筛选")
        .navigationTitle("机会")
        .sheet(isPresented: $editingPreferences) { PreferencesEditor(draft: preferences) }
    }

    @ViewBuilder
    private func recommendationRows(_ matches: [Casting], profile: ModelProfile?) -> some View {
        ForEach(matches.prefix(3)) { casting in recommendationRow(casting, profile: profile) }
        if matches.count > 3 {
            NavigationLink("查看全部 \(matches.count) 条") {
                List(matches) { casting in recommendationRow(casting, profile: profile) }
                    .navigationTitle(profile == nil ? "按偏好推荐" : "模卡匹配")
            }
        }
    }

    private func recommendationRow(_ casting: Casting, profile: ModelProfile?) -> some View {
        NavigationLink {
            CastingDetailScreen(castingID: casting.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                CastingRow(casting: casting)
                if let profile {
                    Text(profile.castingMatchReasons(casting).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct PreferencesEditor: View {
    @EnvironmentObject private var store: CastingStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: CastingPreferences
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("地点与报酬") {
                    TextField("意向城市（选填）", text: $draft.city)
                    Toggle("仅付费项目", isOn: $draft.paidOnly)
                    Toggle("仅远程项目", isOn: $draft.remoteOnly)
                }
                Section("拍摄类型（选填，可多选）") {
                    ForEach(PortfolioCategory.allCases) { kind in
                        Toggle(kind.rawValue, isOn: Binding(
                            get: { draft.categories.contains(kind) },
                            set: { if $0 { draft.categories.insert(kind) } else { draft.categories.remove(kind) } }
                        ))
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("接拍偏好")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do { try store.savePreferences(draft); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
        }
    }
}

private struct CastingRow: View {
    let casting: Casting

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(casting.category.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.tint)
            Text(casting.title).font(.headline)
            Text(casting.rateLabel).font(.subheadline.weight(.semibold))
            Text("\(casting.remote ? "远程" : casting.city) · \(casting.shootDate.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
    }
}

private struct CastingDetailScreen: View {
    @EnvironmentObject private var store: CastingStore
    let castingID: UUID
    @State private var editionID: UUID?
    @State private var projectID: UUID?
    @State private var answer = ""
    @State private var note = ""
    @State private var error: String?

    var body: some View {
        if let casting = store.state.castings.first(where: { $0.id == castingID }) {
            Form {
                Section {
                    CastingRow(casting: casting)
                    LabeledContent("发布方", value: casting.publisher)
                    if !casting.brand.cleaned.isEmpty { LabeledContent("合作品牌", value: casting.brand) }
                    LabeledContent("预计工时", value: "\(casting.hours) 小时")
                    LabeledContent("拍摄时间", value: casting.shootDate.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("申请截止", value: casting.deadline.formatted(date: .abbreviated, time: .shortened))
                    if casting.publicUse {
                        LabeledContent("使用渠道", value: casting.usageChannels)
                        LabeledContent("使用地区", value: casting.usageTerritory)
                        LabeledContent("使用期限", value: casting.usageTerm)
                    } else {
                        Text("成片不公开使用。")
                    }
                    if casting.compensation == .collaboration { Text(casting.deliverables) }
                    if !casting.summary.cleaned.isEmpty { Text(casting.summary) }
                } header: { Text("拍摄信息") }

                Section("申请") {
                    if store.state.applications.contains(where: { $0.castingID == castingID }) {
                        Label("已提交申请", systemImage: "checkmark.circle")
                    } else if !casting.acceptsApplications {
                        Text("申请已截止。")
                    } else if let profile = editionID.flatMap({ store.state.releases?[$0] }) ?? store.state.published {
                        Picker("申请模卡", selection: $editionID) {
                            Text("默认模卡 · 个人主页").tag(nil as UUID?)
                            ForEach((store.state.editions ?? []).filter { $0.id != store.state.defaultEditionID && store.state.releases?[$0.id] != nil }) { edition in
                                Text(store.state.releases?[edition.id]?.cardName ?? edition.name).tag(Optional(edition.id))
                            }
                        }
                        .onChange(of: editionID) { _, _ in projectID = nil }
                        NavigationLink("查看甲方可见的模卡") {
                            PortfolioPreview(profile: profile, featuredProjectID: projectID)
                        }
                        Picker("附上精选作品", selection: $projectID) {
                            Text("使用主页默认作品").tag(nil as UUID?)
                            ForEach(profile.projects) { Text($0.title).tag(Optional($0.id)) }
                        }
                        if !casting.question.cleaned.isEmpty {
                            Text(casting.question)
                            TextField("回答（必填）", text: $answer, axis: .vertical)
                        }
                        TextField("给甲方的留言（选填）", text: $note, axis: .vertical)
                        if let error { Text(error).foregroundStyle(.red) }
                        Button("用已发布模卡申请") {
                            do {
                                try store.apply(castingID: castingID, editionID: editionID, projectID: projectID, answer: answer, note: note)
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                        .fontWeight(.semibold)
                    } else {
                        Text("先在「我 → 编辑资料与模卡」发布你的模卡，再回来申请。")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("机会详情")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct RecruiterScreen: View {
    @EnvironmentObject private var store: CastingStore
    @State private var showCreate = false

    @State private var filter = "全部"

    var body: some View {
        List {
            Section {
                Button("发布机会", systemImage: "plus") { showCreate = true }
                    .fontWeight(.semibold)
            }
            Section {
                Picker("岗位状态", selection: $filter) {
                    ForEach(["全部", "招募中", "已结束"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                let postings = store.state.castings.filter {
                    filter == "全部" || ($0.acceptsApplications ? "招募中" : "已结束") == filter
                }
                if postings.isEmpty { Text("当前状态没有岗位。").foregroundStyle(.secondary) }
                ForEach(postings) { casting in
                    NavigationLink {
                        ApplicantsScreen(castingID: casting.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            CastingRow(casting: casting)
                            Text("\(store.state.applications.filter { $0.castingID == casting.id }.count) 份申请 · \(casting.acceptsApplications ? "招募中" : "已结束")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("已发布的机会") }
        }
        .navigationTitle("招聘工作台")
        .sheet(isPresented: $showCreate) {
            NavigationStack { CastingEditor() }
        }
    }
}

private struct CastingEditor: View {
    @EnvironmentObject private var store: CastingStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Casting()
    @State private var notice: String?

    var body: some View {
        Form {
            Section("项目") {
                TextField("招募标题", text: $draft.title)
                TextField("发布方", text: $draft.publisher)
                TextField("合作品牌（选填）", text: $draft.brand)
                Picker("项目类型", selection: $draft.category) {
                    ForEach(PortfolioCategory.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("远程拍摄", isOn: $draft.remote)
                if !draft.remote { TextField("拍摄城市", text: $draft.city) }
                TextField("拍摄说明（选填）", text: $draft.summary, axis: .vertical)
            }

            Section("档期与费用") {
                DatePicker("拍摄时间", selection: $draft.shootDate)
                DatePicker("申请截止", selection: $draft.deadline)
                TextField("预计工时", text: $draft.hours).keyboardType(.decimalPad)
                Picker("报酬类型", selection: $draft.compensation) {
                    ForEach(Compensation.allCases) { Text($0.rawValue).tag($0) }
                }
                if draft.compensation == .paid {
                    TextField("金额", text: $draft.amount).keyboardType(.decimalPad)
                    Picker("币种", selection: $draft.currency) {
                        ForEach(Currency.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("计价单位", selection: $draft.rateUnit) {
                        ForEach(RateUnit.allCases) { Text($0.rawValue).tag($0) }
                    }
                } else {
                    TextField("互免交付，例如提供 5 张精修", text: $draft.deliverables, axis: .vertical)
                }
            }

            Section("成片使用") {
                Toggle("成片会公开使用", isOn: $draft.publicUse)
                if draft.publicUse {
                    TextField("渠道，例如品牌官网", text: $draft.usageChannels)
                    TextField("地区，例如美国", text: $draft.usageTerritory)
                    TextField("期限，例如 3 个月", text: $draft.usageTerm)
                }
            }

            Section {
                TextField("项目问题（选填）", text: $draft.question, axis: .vertical)
            } header: {
                Text("申请要求")
            } footer: {
                Text("所有申请会附带模特的已发布模卡。")
            }

            Section {
                if let notice { Text(notice).foregroundStyle(.red) }
                Button("发布 Casting") {
                    do {
                        try store.publishCasting(draft)
                        dismiss()
                    } catch {
                        notice = error.localizedDescription
                    }
                }
                .fontWeight(.semibold)
            }
        }
        .navigationTitle("发布机会")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
    }
}

private struct ApplicantsScreen: View {
    @EnvironmentObject private var store: CastingStore
    let castingID: UUID
    @State private var notice: String?

    var body: some View {
        List {
            if let casting = store.state.castings.first(where: { $0.id == castingID }) {
                Section {
                    CastingRow(casting: casting)
                    if casting.acceptsApplications {
                        Button("结束招募") {
                            do { try store.closeCasting(castingID) }
                            catch { notice = error.localizedDescription }
                        }
                    }
                    if let notice { Text(notice).foregroundStyle(.red) }
                }
            }
            Section("收到的申请") {
                let applications = store.state.applications.filter { $0.castingID == castingID }
                if applications.isEmpty { Text("还没有申请。").foregroundStyle(.secondary) }
                ForEach(applications) { application in
                    NavigationLink {
                        List {
                            Section("资料") {
                                NavigationLink("查看提交的模卡和作品") {
                                    PortfolioPreview(
                                        profile: application.profile, featuredProjectID: application.selectedProjectID
                                    )
                                }
                                if !application.answer.isEmpty { LabeledContent("答复", value: application.answer) }
                                if !application.note.isEmpty { LabeledContent("留言", value: application.note) }
                            }
                        }
                        .navigationTitle(application.profile.name)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(application.profile.name).font(.headline)
                            Text(application.submittedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("申请管理")
    }
}
