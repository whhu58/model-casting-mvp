import CryptoKit
import ImageIO
import PDFKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PortfolioScreen: View {
    var createVariantOnOpen = false
    @EnvironmentObject private var store: CastingStore
    @State private var draft = ModelProfile()
    @State private var editions: [CardEdition] = []
    @State private var active = UUID()
    @State private var preview = ModelProfile()
    @State private var loaded = false
    @State private var notice: String?
    @Environment(\.scenePhase) private var phase
    @State private var editingBirthday = false
    @State private var birthdaySelection = Date.now
    @State private var showPreview = false

    var body: some View {
        Form {
            if store.state.published == nil {
                Section {
                    Label("建立第一张模卡", systemImage: "person.crop.rectangle")
                        .font(.headline)
                    Text("填写职业资料和生日，添加一个作品项目，再选片并发布。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Section {
                TextField("职业名", text: $draft.name)
                TextField("常驻城市", text: $draft.city)
                TextField("一句话介绍", text: $draft.bio, axis: .vertical)
                TextField("商务邮箱", text: $draft.email.text)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                Button {
                    birthdaySelection = draft.birthday.flatMap { ModelProfile.dayFormatter.date(from: $0) } ?? .now
                    editingBirthday = true
                } label: {
                    LabeledContent("生日（必填）", value: draft.birthday ?? "选择日期")
                }
            } header: { Text("职业资料") } footer: { Text("生日仅保存在本机草稿中。") }

            Section("身体数据（选填）") {
                TextField("腰围（cm）", text: $draft.waistCM.text).keyboardType(.decimalPad)
                TextField("臀围（cm）", text: $draft.hipsCM.text).keyboardType(.decimalPad)
                TextField("身高", text: $draft.heightValue.text).keyboardType(.decimalPad)
                Picker("身高单位", selection: Binding(get: { draft.heightUnit ?? "cm" }, set: { draft.changeHeightUnit(to: $0) })) {
                    Text("cm").tag("cm"); Text("in").tag("in")
                }
                TextField("鞋码", text: $draft.shoeSize.text).keyboardType(.decimalPad)
                Picker("鞋码体系", selection: $draft.shoeSystem.defaulting("EU")) {
                    ForEach(["EU", "US", "UK"], id: \.self) { Text($0) }
                }
                Toggle("公开鞋码", isOn: $draft.showShoes.defaulting(false))
                if !draft.measurements.cleaned.isEmpty {
                    TextField("旧版尺寸备注", text: $draft.measurements)
                }
                Toggle("公开身高与围度", isOn: $draft.showMeasurements)
            }

            Section("作品") {
                ForEach($draft.projects) { $project in
                    NavigationLink {
                        ProjectEditor(project: $project)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(project.title.cleaned.isEmpty ? "新项目" : project.title)
                            Text("\(project.category.rawValue) · \(project.photos.count) 张")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { indices in
                    draft.projects.remove(atOffsets: indices)
                    if !draft.projects.contains(where: { $0.id == draft.coverProjectID }) {
                        draft.coverProjectID = nil
                    }
                }
                .onMove { draft.projects.move(fromOffsets: $0, toOffset: $1) }

                Button("新增项目", systemImage: "plus") { draft.projects.append(Project()) }
            }
            Section("模卡工作室") {
                Picker("当前模卡", selection: $active) {
                    ForEach(editions) { Text($0.id == store.state.defaultEditionID ? $0.name + " · 默认" : $0.name).tag($0.id) }
                }
                if let i = editions.firstIndex(where: { $0.id == active }) {
                    NavigationLink("选片、排序与版式") {
                        EditionEditor(edition: $editions[i], projects: draft.projects)
                    }
                    Button("复制为定向版本") {
                        duplicate(editions[i])
                    }
                }
                NavigationLink("浏览职业主页") { PortfolioPreview(profile: draft.publishedCopy()) }
                if let published = store.state.releases?[active] {
                    if active != store.state.defaultEditionID {
                        Button("设为个人主页默认模卡") {
                            do { try store.makeDefault(active); notice = "已更新个人主页的默认模卡。" }
                            catch { notice = error.localizedDescription }
                        }
                    }
                    NavigationLink("分享已发布模卡") { CardDelivery(profile: published) }
                }
            }

            Section {
                if let error = store.loadError {
                    Text(error).foregroundStyle(.red)
                }
                if let notice {
                    Text(notice).font(.footnote)
                }
                Button("保存草稿") { save(publish: false) }
                Button("预览模卡") {
                    do { preview = try currentSnapshot(); showPreview = true }
                    catch { notice = error.localizedDescription }
                }
                Button(store.state.releases?[active] == nil ? "发布当前版本" : "更新当前版本") {
                    save(publish: true)
                }
                .fontWeight(.semibold)
            } footer: {
                Text("本机演示。发布版本用于机会投递，草稿单独保存。")
            }
        }
        .navigationTitle("编辑资料与模卡")
        .toolbar { EditButton() }
        .onAppear {
            guard !loaded else { return }
            draft = store.state.draft
            if let id = draft.coverProjectID, !draft.projects.contains(where: { $0.id == id }) {
                draft.coverProjectID = nil
            }
            editions = store.state.editions ?? []
            if editions.isEmpty {
                var first = CardEdition()
                for project in draft.projects where project.isPrivate != true {
                    for image in project.photos {
                        first.picks.append(CardPick(projectID: project.id, digest: image.photoKey))
                    }
                }
                editions = [first]
            }
            active = store.state.activeEdition ?? editions[0].id
            loaded = true
            if createVariantOnOpen {
                let defaultID = store.state.defaultEditionID ?? store.state.releases?.first {
                    $0.value.issued == store.state.published?.issued
                }?.key
                if let edition = editions.first(where: { $0.id == defaultID }) {
                    duplicate(edition)
                }
            }
        }
        .onChange(of: phase) { _, phase in
            if phase == .inactive, loaded { save(publish: false) }
        }
        .onDisappear { if loaded { save(publish: false) } }
        .sheet(isPresented: $editingBirthday) {
            NavigationStack {
                DatePicker("出生日期", selection: $birthdaySelection, in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .navigationTitle("设置生日")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { editingBirthday = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                draft.birthday = ModelProfile.dayFormatter.string(from: birthdaySelection)
                                editingBirthday = false
                            }
                        }
                    }
            }.presentationDetents([.medium])
        }
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                PortfolioPreview(profile: preview)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showPreview = false } } }
            }
        }
    }

    private func duplicate(_ source: CardEdition) {
        var copy = source
        copy.id = UUID()
        copy.name += " · 定向版"
        editions.append(copy)
        active = copy.id
        save(publish: false)
    }

    private func currentSnapshot() throws -> ModelProfile {
        guard let edition = editions.first(where: { $0.id == active }) else { throw CastingError("请选择模卡。") }
        return try edition.snapshot(from: draft)
    }

    private func save(publish: Bool) {
        do {
            let release = publish ? try currentSnapshot() : nil
            try store.saveStudio(draft, editions: editions, active: active, release: release)
            notice = publish ? "模卡已发布，可前往机会页面申请。" : "草稿已保存。"
        } catch {
            notice = error.localizedDescription
        }
    }
}

struct ProjectEditor: View {
    @Binding var project: Project
    @State private var selections: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var notice: String?

    var body: some View {
        Form {
            Section("项目信息") {
                TextField("项目名", text: $project.title)
                TextField("品牌 / 客户（选填）", text: $project.brand)
                TextField("本人角色", text: $project.role.text)
                TextField("项目年份", text: $project.year.text).keyboardType(.numberPad)
                TextField("团队署名", text: $project.credit.text)
                TextField("公开出处 URL", text: $project.source.text).keyboardType(.URL)
                TextField("风格标签", text: $project.tags.text)
                Toggle("仅自己可见", isOn: $project.isPrivate.defaulting(false))
                if project.category == .digitals {
                    DatePicker("拍摄日期", selection: $project.takenOn.defaulting(Date.now), in: ...Date.now, displayedComponents: .date)
                    if project.takenOn == nil { Button("记录为今天") { project.takenOn = .now } }
                }
                Picker("作品类型", selection: $project.category) {
                    ForEach(PortfolioCategory.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Section {
                ForEach(project.photos.indices, id: \.self) { index in
                    HStack(spacing: 14) {
                        PhotoTile(bytes: project.photos[index], height: 75)
                            .frame(width: 64)
                        Text(index == 0 ? "封面" : "照片 \(index + 1)")
                        Spacer()
                        if index != 0 {
                            Button("设为封面") {
                                let photo = project.photos.remove(at: index)
                                project.photos.insert(photo, at: 0)
                            }
                            .buttonStyle(.borderless)
                            .disabled(importing)
                        }
                    }
                }
                .onDelete { project.photos.remove(atOffsets: $0) }

                if project.photos.count < 5 {
                    PhotosPicker(
                        selection: $selections,
                        maxSelectionCount: 5 - project.photos.count,
                        matching: .images
                    ) {
                        Label("从照片图库添加", systemImage: "photo.on.rectangle")
                    }
                    .disabled(importing)
                }
                if importing { ProgressView("正在导入照片…") }
                if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("项目照片")
            } footer: {
                Text("每个项目最多 5 张。首图作为项目封面。")
            }
            .deleteDisabled(importing)
        }
        .navigationTitle("作品项目")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(importing)
        .onChange(of: selections) { _, items in
            guard !items.isEmpty, !importing else { return }
            importing = true
            Task {
                var photos: [Data] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let thumbnail = Self.thumbnail(data) {
                        photos.append(thumbnail)
                    }
                }
                project.photos.append(contentsOf: photos.prefix(max(0, 5 - project.photos.count)))
                notice = photos.count == items.count ? nil : "部分照片无法读取，请重试。"
                selections = []
                importing = false
            }
        }
    }

    private static func thumbnail(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1400,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.8)
    }
}

struct PortfolioPreview: View {
    var profile: ModelProfile
    var featuredProjectID: UUID?
    @State private var category: PortfolioCategory?
    @State private var byYear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let name = profile.cardName { Text(name.uppercased()).font(.caption.weight(.bold)).tracking(2) }
                if profile.layout != "项目精选卡", let cover = profile.coverProject?.photos.first {
                    PhotoTile(bytes: cover, height: 280)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(profile.name.cleaned.isEmpty ? "职业名" : profile.name)
                        .font(.system(.largeTitle, design: .serif, weight: .semibold))
                    Text(profile.city).foregroundStyle(.secondary)
                    if !profile.bio.cleaned.isEmpty { Text(profile.bio) }
                    if !profile.sizeLine.isEmpty {
                        Text(profile.sizeLine).font(.subheadline).foregroundStyle(.secondary)
                    }
                }

                if let email = profile.email, let url = URL(string: "mailto:" + email) {
                    Link(email, destination: url)
                }
                if profile.layout == "经典双面卡", let order = profile.imageOrder {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(order) { item in
                                if let project = profile.projects.first(where: { $0.id == item.projectID }), project.photos.indices.contains(item.index) {
                                    NavigationLink {
                                        ScrollView { ProjectPreview(project: project).padding() }
                                    } label: { PhotoTile(bytes: project.photos[item.index], height: 160).frame(width: 120) }
                                }
                            }
                        }
                    }
                }
                if let featuredProjectID,
                   let featured = profile.projects.first(where: { $0.id == featuredProjectID }) {
                    Text("申请精选作品").font(.headline)
                    ProjectPreview(project: featured)
                }

                if !profile.projects.isEmpty {
                    Picker("作品分类", selection: $category) {
                        Text("全部").tag(nil as PortfolioCategory?)
                        ForEach(PortfolioCategory.allCases.filter { kind in
                            profile.projects.contains(where: { $0.category == kind })
                        }) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    .pickerStyle(.menu)

                    Toggle("按经历年份排列", isOn: $byYear)
                    let visible = profile.projects.filter { category == nil || $0.category == category }
                    ForEach(byYear ? visible.sorted { ($0.year ?? "") > ($1.year ?? "") } : visible) {
                        ProjectPreview(project: $0)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("模卡预览")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProjectPreview: View {
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(project.title).font(.title3.weight(.semibold))
            Text(project.byline)
                .font(.subheadline).foregroundStyle(.secondary)
            if let tags = project.tags, !tags.isEmpty { Text(tags).font(.caption) }
            if let date = project.takenOn { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption) }
            if let raw = project.source, let url = URL(string: raw), ["https", "http"].contains(url.scheme ?? "") {
                Link("查看作品出处", destination: url)
            }
            ScrollView(.horizontal) {
                HStack {
                    ForEach(project.photos.indices, id: \.self) { index in
                        PhotoTile(bytes: project.photos[index], height: 180).frame(width: 132)
                    }
                }
            }
        }
    }
}

private struct PhotoTile: View {
    let bytes: Data
    let height: CGFloat

    var body: some View {
        Color(uiColor: .secondarySystemBackground)
            .frame(height: height)
            .overlay {
                if let photo = UIImage(data: bytes) {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .accessibilityLabel("作品照片")
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private extension Binding where Value == String? {
    var text: Binding<String> { defaulting("") }
}

private extension Binding {
    func defaulting<T>(_ fallback: T) -> Binding<T> where Value == T? {
        Binding<T>(get: { wrappedValue ?? fallback }, set: { wrappedValue = $0 })
    }
}

private extension Data {
    var photoKey: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }

    func cropped(_ focus: String) -> Data {
        guard focus != "原图", let image = UIImage(data: self)?.cgImage else { return self }
        let side = CGFloat(Swift.min(image.width, image.height))
        let offset: CGFloat = focus == "居中" ? 0.5 : (focus == "靠前" ? 0 : 1)
        let rect = CGRect(x: (CGFloat(image.width) - side) * offset,
                          y: (CGFloat(image.height) - side) * offset, width: side, height: side)
        guard let crop = image.cropping(to: rect) else { return self }
        return UIImage(cgImage: crop).jpegData(compressionQuality: 0.9) ?? self
    }
}

private struct EditionEditor: View {
    @Binding var edition: CardEdition
    let projects: [Project]

    var body: some View {
        List {
            Section("模卡设置") {
                TextField("模卡名称", text: $edition.name)
                Toggle("显示已授权公开的尺寸", isOn: $edition.includeSizes.defaulting(true))
                Picker("版式", selection: $edition.layout) {
                    Text("经典双面卡").tag("经典双面卡")
                    Text("项目精选卡").tag("项目精选卡")
                }
            }
            Section("已选照片 · 首张作为主图") {
                ForEach($edition.picks) { $pick in
                    let project = projects.first { $0.id == pick.projectID }
                    HStack {
                        if let photo = project?.photos.first(where: { $0.photoKey == pick.digest }) {
                            PhotoTile(bytes: photo.cropped(pick.focus), height: 70).frame(width: 56)
                        }
                        VStack(alignment: .leading) {
                            Text(project?.title ?? "项目已移除")
                            Picker("裁切", selection: $pick.focus) {
                                ForEach(["原图", "靠前", "居中", "靠后"], id: \.self) { Text($0) }
                            }
                        }
                    }
                }
                .onMove { edition.picks.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { edition.picks.remove(atOffsets: $0) }
            }
            ForEach(projects.filter { $0.isPrivate != true }) { project in
                Section(project.title) {
                    ForEach(project.photos.indices, id: \.self) { index in
                        let data = project.photos[index]
                        let key = data.photoKey
                        Button {
                            edition.picks.append(CardPick(projectID: project.id, digest: key))
                        } label: {
                            HStack { PhotoTile(bytes: data, height: 66).frame(width: 56); Text("添加照片 \(index + 1)") }
                        }
                        .disabled(edition.picks.contains { $0.projectID == project.id && $0.digest == key })
                    }
                }
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("编辑模卡")
    }
}

private extension CardEdition {
    func snapshot(from draft: ModelProfile) throws -> ModelProfile {
        guard !name.cleaned.isEmpty, !picks.isEmpty else { throw CastingError("请为模卡命名并选择照片。") }
        var permitted = draft
        if includeSizes == false { permitted.showMeasurements = false; permitted.showShoes = false }
        var card = permitted.publishedCopy()
        card.projects = []
        card.imageOrder = []
        for pick in picks {
            guard let original = draft.projects.first(where: { $0.id == pick.projectID && $0.isPrivate != true }),
                  let bytes = original.photos.first(where: { $0.photoKey == pick.digest }) else {
                throw CastingError("选片包含私密或已移除的照片，请在编辑器中移除。")
            }
            guard !(original.role ?? "").cleaned.isEmpty, !(original.year ?? "").cleaned.isEmpty else {
                throw CastingError("请为「\(original.title)」填写本人角色与项目年份。")
            }
            if !card.projects.contains(where: { $0.id == original.id }) {
                var entry = original
                entry.photos = []
                card.projects.append(entry)
            }
            guard let i = card.projects.firstIndex(where: { $0.id == original.id }) else { continue }
            card.imageOrder?.append(PublishedPhoto(id: pick.id, projectID: original.id, index: card.projects[i].photos.count))
            card.projects[i].photos.append(bytes.cropped(pick.focus))
        }
        var validation = draft
        validation.projects = card.projects
        if let error = validation.publicationError { throw CastingError(error) }
        card.cardName = name.cleaned
        card.layout = layout
        card.coverProjectID = picks.first?.projectID
        card.issued = .now
        return card
    }

}

struct PortfolioHome: View {
    @EnvironmentObject private var store: CastingStore

    var body: some View {
        Group {
            if let profile = store.state.published {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ProfileHeader(profile: profile, caption: "默认模卡", showOwnAvatar: true) {
                            NavigationLink("预览默认模卡") { PortfolioPreview(profile: profile) }
                                .buttonStyle(.borderedProminent)
                            if profile.issued != nil {
                                NavigationLink("分享模卡") { CardDelivery(profile: profile) }
                                    .buttonStyle(.bordered)
                            }
                        }
                        ProfileCredits(projects: profile.projects)
                        versions
                    }.padding()
                }
            } else {
                ContentUnavailableView {
                    Label("建立你的个人主页", systemImage: "person.crop.circle")
                } description: {
                    Text("你的第一张模卡会成为默认职业主页。")
                } actions: {
                    NavigationLink(store.state.editions == nil ? "开始建立模卡" : "继续编辑草稿") {
                        PortfolioScreen()
                    }.buttonStyle(.borderedProminent)
                    NavigationLink("查看 JIN 示例") { SampleModelProfile() }
                        .buttonStyle(.bordered)
                }
            }
        }
        .navigationTitle("我")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    NavigationLink("编辑资料与模卡") { PortfolioScreen() }
                    NavigationLink("编辑头像") {
                        CommunityAvatarEditor()
                    }
                    NavigationLink("查看 JIN 示例") { SampleModelProfile() }
                } label: {
                    Label("主页选项", systemImage: "ellipsis.circle")
                }
            }
        }
    }

    private var versions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text("定向模卡").font(.title2.weight(.medium))
            ForEach(store.state.editions ?? []) { edition in
                if edition.id != store.state.defaultEditionID,
                   let release = store.state.releases?[edition.id], release.issued != store.state.published?.issued {
                    NavigationLink {
                        PortfolioPreview(profile: release)
                    } label: {
                        Label(release.cardName ?? edition.name, systemImage: "rectangle.on.rectangle")
                    }
                }
            }
            NavigationLink("从默认模卡创建定向版") { PortfolioScreen(createVariantOnOpen: true) }
            NavigationLink("管理模卡版本") { PortfolioScreen() }
        }
    }
}

private struct ProfileHeader<Actions: View>: View {
    let profile: ModelProfile
    let caption: String
    var showOwnAvatar = false
    @AppStorage("communityAvatar") private var avatar = ""
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let cover = profile.coverProject?.photos.first {
                PhotoTile(bytes: cover, height: 350)
            }
            Text(caption).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack {
                if showOwnAvatar { CommunityAvatar(name: profile.name, encoded: avatar, size: 56) }
                Text(profile.name).font(.system(size: 40, weight: .medium, design: .serif))
            }
            if !profile.city.isEmpty { Text(profile.city).foregroundStyle(.secondary) }
            if !profile.bio.isEmpty { Text(profile.bio) }
            if !profile.sizeLine.isEmpty { Text(profile.sizeLine).foregroundStyle(.secondary) }
            HStack { actions() }
        }
    }
}

private struct ProfileCredits: View {
    let projects: [Project]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text("精选经历").font(.title2.weight(.medium))
            ForEach(projects) { project in
                NavigationLink {
                    ScrollView { ProjectPreview(project: project).padding() }.navigationTitle(project.title)
                } label: {
                    HStack {
                        if let first = project.photos.first { PhotoTile(bytes: first, height: 82).frame(width: 70) }
                        VStack(alignment: .leading) {
                            Text(project.title).font(.headline)
                            Text(project.byline).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }.buttonStyle(.plain)
            }
        }
    }
}

private struct SampleModelProfile: View {
    @State private var importing = false
    @State private var error: String?
    @State private var photos: [Data] = []
    @State private var measurements: [String] = []

    private var sample: ModelProfile {
        let projects = [
            Project(title: "封面肖像", category: .creative, photos: photo(at: 0)),
            Project(title: "CHAGEE × 闻献", brand: "霸王茶姬 / 闻献", category: .campaign, photos: photo(at: 1)),
            Project(title: "MALVIE 1 月刊封面", brand: "MALVIE", category: .editorial, photos: photo(at: 2)),
            Project(title: "Insidedot Lookbook", brand: "Insidedot", category: .lookbook, photos: photo(at: 3))
        ]
        var profile = ModelProfile(name: "JIN", bio: "品牌广告 · 杂志 · Lookbook", projects: projects,
                                   coverProjectID: projects.first?.id, cardName: "默认模卡")
        if measurements.count == 5 {
            profile.heightValue = measurements[0]
            profile.heightUnit = "cm"
            profile.measurements = "胸围 " + measurements[1] + " cm"
            profile.waistCM = measurements[2]
            profile.hipsCM = measurements[3]
            profile.shoeSize = measurements[4]
            profile.shoeSystem = ""
            profile.showMeasurements = true
            profile.showShoes = true
        }
        return profile
    }

    private func photo(at index: Int) -> [Data] {
        photos.indices.contains(index) ? [photos[index]] : []
    }

    var body: some View {
        ScrollView {
            let profile = sample
            VStack(alignment: .leading, spacing: 22) {
                ProfileHeader(profile: profile, caption: "JIN · 资料示例") {
                    Button(photos.isEmpty ? "导入 JIN 的 PDF" : "更换 PDF") { importing = true }
                        .buttonStyle(.bordered)
                }
                if photos.isEmpty {
                    Text("选择原始资料，预览封面、作品与尺寸。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let error { Text(error).font(.subheadline).foregroundStyle(.red) }
                ProfileCredits(projects: profile.projects)
                Divider()
                Text("定向模卡").font(.title2.weight(.medium))
                variant("品牌广告版", category: .campaign, profile: profile)
                variant("Editorial 版", category: .editorial, profile: profile)
            }.padding()
        }
        .navigationTitle("个人主页示例")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            do {
                try readSample(try result.get())
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }

    private func variant(_ name: String, category: PortfolioCategory, profile: ModelProfile) -> some View {
        var profile = profile
        profile.cardName = name
        profile.projects = profile.projects.filter { $0.category == category }
        profile.coverProjectID = profile.projects.first?.id
        let card = profile
        return NavigationLink(name) { PortfolioPreview(profile: card) }
    }

    private func readSample(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let pdf = PDFDocument(url: url), let cover = pdf.page(at: 0)?.string,
              cover.contains("JIN"), cover.contains("Height"), pdf.pageCount >= 19 else {
            throw CastingError("请选择 JIN 的原始作品集 PDF。")
        }
        let crops: [(Int, CGRect)] = [
            (0, CGRect(x: 0, y: 0.078, width: 0.31, height: 0.92)),
            (6, CGRect(x: 0.648, y: 0.147, width: 0.296, height: 0.705)),
            (4, CGRect(x: 0.025, y: 0.221, width: 0.239, height: 0.557)),
            (18, CGRect(x: 0.028, y: 0.21, width: 0.30, height: 0.57))
        ]
        let images = crops.compactMap { page, crop -> Data? in
            guard let page = pdf.page(at: page),
                  let full = page.thumbnail(of: CGSize(width: 1200, height: 675), for: .mediaBox).cgImage else { return nil }
            let x = CGFloat(full.width)
            let y = CGFloat(full.height)
            let rect = CGRect(x: crop.minX * x, y: crop.minY * y, width: crop.width * x, height: crop.height * y)
            guard let picture = full.cropping(to: rect) else { return nil }
            return UIImage(cgImage: picture).jpegData(compressionQuality: 0.82)
        }
        guard images.count == crops.count else { throw CastingError("无法读取示例 PDF 图像。") }
        photos = images
        let tail = cover.components(separatedBy: "Height").last ?? ""
        let expression = try NSRegularExpression(pattern: #"[0-9]+(?:[.][0-9]+)?"#)
        let values = expression.matches(in: tail, range: NSRange(tail.startIndex..., in: tail))
            .compactMap { Range($0.range, in: tail).map { String(tail[$0]) } }
        measurements = values.count == 5 ? values : []
    }
}
