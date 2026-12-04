import ImageIO
import PhotosUI
import SwiftUI
import UIKit

struct PortfolioScreen: View {
    @EnvironmentObject private var store: CastingStore
    @State private var draft = ModelProfile()
    @State private var loaded = false
    @State private var notice: String?
    @State private var showPreview = false

    var body: some View {
        Form {
            Section {
                TextField("职业名", text: $draft.name)
                TextField("常驻城市", text: $draft.city)
                TextField("一句话介绍", text: $draft.bio, axis: .vertical)
                TextField("尺寸（选填，例如 182 cm）", text: $draft.measurements)
                if !draft.measurements.cleaned.isEmpty {
                    Toggle("模卡公开尺寸", isOn: $draft.showMeasurements)
                }
            } header: {
                Text("职业资料")
            } footer: {
                Text("职业名和城市为发布必填项。")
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
                if !draft.projects.isEmpty {
                    Picker("模卡封面", selection: $draft.coverProjectID) {
                        Text("首个项目").tag(nil as UUID?)
                        ForEach(draft.projects) { project in
                            Text(project.title.cleaned.isEmpty ? "新项目" : project.title)
                                .tag(Optional(project.id))
                        }
                    }
                }
            }

            Section {
                if let error = store.loadError {
                    Text(error).foregroundStyle(.red)
                }
                if let error = draft.publicationError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
                if let notice {
                    Text(notice).font(.footnote)
                }
                Button("保存草稿") { save(publish: false) }
                Button("预览模卡") { showPreview = true }
                Button(store.state.published == nil ? "发布模卡" : "更新发布版本") {
                    save(publish: true)
                }
                .fontWeight(.semibold)
            } footer: {
                Text("本机演示。发布版本用于机会投递，草稿单独保存。")
            }
        }
        .navigationTitle("我的模卡")
        .toolbar { EditButton() }
        .onAppear {
            guard !loaded else { return }
            draft = store.state.draft
            if let id = draft.coverProjectID, !draft.projects.contains(where: { $0.id == id }) {
                draft.coverProjectID = nil
            }
            loaded = true
        }
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                PortfolioPreview(profile: draft.publishedCopy())
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showPreview = false } } }
            }
        }
    }

    private func save(publish: Bool) {
        do {
            try store.saveProfile(draft, publish: publish)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let cover = profile.coverProject?.photos.first {
                    PhotoTile(bytes: cover, height: 280)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(profile.name.cleaned.isEmpty ? "职业名" : profile.name)
                        .font(.system(.largeTitle, design: .serif, weight: .semibold))
                    Text(profile.city).foregroundStyle(.secondary)
                    if !profile.bio.cleaned.isEmpty { Text(profile.bio) }
                    if profile.showMeasurements, !profile.measurements.cleaned.isEmpty {
                        Text(profile.measurements).font(.subheadline).foregroundStyle(.secondary)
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

                    ForEach(profile.projects.filter { category == nil || $0.category == category }) {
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
            Text(project.brand.cleaned.isEmpty ? project.category.rawValue : "\(project.brand) · \(project.category.rawValue)")
                .font(.subheadline).foregroundStyle(.secondary)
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
