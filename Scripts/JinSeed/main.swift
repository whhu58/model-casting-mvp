import AppKit
import CryptoKit
import Foundation
import PDFKit

private func photo(_ pdf: PDFDocument, page index: Int, region: CGRect) throws -> Data {
    guard let page = pdf.page(at: index) else { throw CastingError("PDF 缺少示例页。") }
    let preview = page.thumbnail(of: CGSize(width: 1200, height: 675), for: .mediaBox)
    var bounds = CGRect(origin: .zero, size: preview.size)
    guard let cg = preview.cgImage(forProposedRect: &bounds, context: nil, hints: nil) else {
        throw CastingError("无法读取 PDF 图片。")
    }
    let w = CGFloat(cg.width), h = CGFloat(cg.height)
    let rect = CGRect(x: region.minX*w, y: region.minY*h, width: region.width*w, height: region.height*h)
    guard let crop = cg.cropping(to: rect) else { throw CastingError("无法裁剪 PDF 图片。") }
    let bitmap = NSBitmapImageRep(cgImage: crop)
    for quality in [0.76, 0.58, 0.42, 0.25] {
        if let jpg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]), jpg.count <= 100_000 {
            return jpg
        }
    }
    throw CastingError("无法压缩 PDF 图片。")
}

private func seed(pdf: URL, stateFile: URL, replaceProfile: Bool) throws {
    let manager = FileManager.default
    let exists = manager.fileExists(atPath: stateFile.path)
    var state = exists ? try JSONDecoder().decode(CastingState.self, from: Data(contentsOf: stateFile)) : CastingState()
    let baseID = UUID(uuidString: "9B912603-71B2-4E8C-9DF8-481FD7049201")!
    if state.defaultEditionID == baseID && !replaceProfile {
        print("模拟器已有 JIN 资料，保留现有内容。")
        return
    }
    if (state.published != nil || !state.draft.name.cleaned.isEmpty || !state.draft.projects.isEmpty) && !replaceProfile {
        throw CastingError("模拟器已有资料。确定替换主页与模卡版本时可追加 --replace-profile，原数据会备份。")
    }
    guard let document = PDFDocument(url: pdf), document.pageCount >= 19,
          let cover = document.page(at: 0)?.string, cover.contains("JIN"), cover.contains("Height") else {
        throw CastingError("请选择 JIN 的原始作品集 PDF。")
    }

    let specs: [(String, String, PortfolioCategory, Int, CGRect)] = [
        ("封面肖像", "", .creative, 0, CGRect(x: 0.001, y: 0.079, width: 0.309, height: 0.918)),
        ("CHAGEE × 闻献", "霸王茶姬 / 闻献", .campaign, 6, CGRect(x: 0.649, y: 0.148, width: 0.294, height: 0.704)),
        ("MALVIE 1 月刊封面", "MALVIE", .editorial, 4, CGRect(x: 0.025, y: 0.221, width: 0.239, height: 0.557)),
        ("Insidedot Lookbook", "Insidedot", .lookbook, 18, CGRect(x: 0.056, y: 0.16, width: 0.284, height: 0.677))
    ]
    let projects = try specs.map { title, brand, category, page, rect in
        Project(title: title, brand: brand, category: category, photos: [try photo(document, page: page, region: rect)])
    }
    var profile = ModelProfile(name: "JIN", bio: "品牌广告 · Editorial · Lookbook", projects: projects,
                               coverProjectID: projects.first?.id, cardName: "默认模卡", layout: "项目精选卡")
    let tail = cover.components(separatedBy: "Height").last ?? ""
    let pattern = try NSRegularExpression(pattern: #"[0-9]+(?:[.][0-9]+)?"#)
    let numbers = pattern.matches(in: tail, range: NSRange(tail.startIndex..., in: tail))
        .compactMap { Range($0.range, in: tail).map { String(tail[$0]) } }
    if numbers.count == 5 {
        profile.heightValue = numbers[0]
        profile.heightUnit = "cm"
        profile.measurements = "胸围 \(numbers[1]) cm · 原稿鞋码 \(numbers[4])"
        profile.waistCM = numbers[2]
        profile.hipsCM = numbers[3]
        profile.showMeasurements = true
    }

    let variants: [(UUID, String, [Project])] = [
        (baseID, "默认模卡", projects),
        (UUID(), "品牌广告版", projects.filter { $0.category == .campaign }),
        (UUID(), "Editorial 版", projects.filter { $0.category == .editorial })
    ]
    state.defaultEditionID = nil
    state.activeEdition = baseID
    state.releases = [:]
    state.published = nil
    state.draft = profile
    state.editions = []
    for (index, variant) in variants.enumerated() {
        let (id, name, selection) = variant
        let picks = selection.compactMap { item -> CardPick? in
            guard let bytes = item.photos.first else { return nil }
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            return CardPick(projectID: item.id, digest: digest)
        }
        let edition = CardEdition(id: id, name: name, layout: "项目精选卡", picks: picks)
        var release = profile
        release.cardName = name
        release.projects = selection
        release.coverProjectID = selection.first?.id
        release.issued = Date.now.addingTimeInterval(Double(index))
        release.imageOrder = picks.map { PublishedPhoto(id: $0.id, projectID: $0.projectID, index: 0) }
        state.editions?.append(edition)
        state.release(release, for: id)
    }

    let demoPosts = projects.dropFirst().enumerated().map { index, project in
        ModelPost(id: UUID(uuidString: "9B912603-71B2-4E8C-9DF8-481FD704921\(index)")!, kind: .update,
                  author: "JIN", message: "作品集 · \(project.title)",
                  createdAt: Date.now.addingTimeInterval(-Double(index + 1) * 3600), photos: project.photos)
    }
    let ids = Set(demoPosts.map(\.id))
    state.posts = demoPosts + (state.posts ?? []).filter { !ids.contains($0.id) }
    try manager.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    if exists {
        let backup = stateFile.deletingLastPathComponent().appendingPathComponent("state-before-jin-\(UUID().uuidString).json")
        try manager.copyItem(at: stateFile, to: backup)
        print("原数据已备份到 \(backup.path)")
    }
    try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
    print("已预填 JIN 默认主页、定向模卡和 \(demoPosts.count) 条带照片的本机帖子。")
}

do {
    guard CommandLine.arguments.count >= 3 else { throw CastingError("需要 PDF 和模拟器数据文件的路径。") }
    try seed(pdf: URL(fileURLWithPath: CommandLine.arguments[1]),
             stateFile: URL(fileURLWithPath: CommandLine.arguments[2]),
             replaceProfile: CommandLine.arguments.dropFirst(3).contains("--replace-profile"))
} catch {
    fputs(error.localizedDescription + "\n", stderr)
    exit(1)
}
