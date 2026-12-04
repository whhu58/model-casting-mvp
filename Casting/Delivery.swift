import CoreImage.CIFilterBuiltins
import QuickLook
import SwiftUI
import UIKit

private struct WebPhoto: Encodable {
    let project: String
    let credit: String
    let source: String?
    let jpeg: Data
}

private struct WebCard: Encodable {
    let name: String
    let city: String
    let title: String
    let layout: String
    let size: String
    let email: String
    let date: String
    let photos: [WebPhoto]

    init(_ p: ModelProfile) {
        name = p.name
        city = p.city
        title = p.cardName ?? "模卡"
        layout = p.layout ?? "经典双面卡"
        size = p.sizeLine
        email = p.email ?? ""
        date = p.issued?.formatted(date: .abbreviated, time: .omitted) ?? ""
        photos = (p.imageOrder ?? []).compactMap { item in
            guard let project = p.projects.first(where: { $0.id == item.projectID && $0.isPrivate != true }),
                  project.photos.indices.contains(item.index) else { return nil }
            return WebPhoto(project: project.title, credit: project.byline, source: project.source, jpeg: project.photos[item.index])
        }
    }

    func pdf() throws -> URL {
        guard let cover = photos.first else { throw CastingError("没有可导出的图片。") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CompCard-\(UUID()).pdf")
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        try renderer.writePDF(to: url) { context in
            func label(_ value: String, _ rect: CGRect, _ font: UIFont) {
                (value as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: UIColor.black])
            }
            func photo(_ item: WebPhoto, _ rect: CGRect) {
                guard let image = UIImage(data: item.jpeg) else { return }
                let scale = min(rect.width / image.size.width, rect.height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
            func heading() {
                label(name, CGRect(x: 32, y: 26, width: 530, height: 50), .boldSystemFont(ofSize: 30))
                label([title, city, size].filter { !$0.isEmpty }.joined(separator: "  ·  "), CGRect(x: 32, y: 78, width: 530, height: 44), .systemFont(ofSize: 15))
                label(email + "    " + date, CGRect(x: 32, y: 792, width: 530, height: 40), .systemFont(ofSize: 14))
            }
            context.beginPage()
            heading()
            photo(cover, CGRect(x: 32, y: 126, width: 531, height: 595))
            label(cover.project + " · " + cover.credit, CGRect(x: 32, y: 732, width: 530, height: 54), .systemFont(ofSize: 13))
            let rest = Array(photos.dropFirst())
            let capacity = layout == "项目精选卡" ? 2 : 4
            for (i, item) in rest.enumerated() {
                let slot = i % capacity
                if slot == 0 { context.beginPage(); heading() }
                let cols = capacity / 2
                let w = CGFloat(531 / cols)
                let x = 32 + CGFloat(slot % cols) * w
                let y = 128 + CGFloat(slot / cols) * 322
                photo(item, CGRect(x: x, y: y, width: w - 8, height: 250))
                label(item.project + "\n" + item.credit, CGRect(x: x, y: y + 253, width: w - 8, height: 64), .systemFont(ofSize: 13))
            }
        }
        return url
    }
}

struct CardDelivery: View {
    let profile: ModelProfile
    @AppStorage("sharingOrigin") private var origin = ""
    @State private var token = ""
    @State private var pdfPreview: URL?
    @State private var pdf: URL?
    @State private var link: URL?
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        Form {
            Section("发布版本") {
                Text(profile.cardName ?? "模卡").font(.headline)
                NavigationLink("查看客户视角") { PortfolioPreview(profile: profile) }
                Button("生成 PDF") {
                    do { pdf = try WebCard(profile).pdf() } catch { message = error.localizedDescription }
                }
                if let pdf {
                    Button("预览 PDF") { pdfPreview = pdf }
                    ShareLink("分享 PDF", item: pdf)
                }
            }
            Section("网页与二维码") {
                TextField("分享服务地址", text: $origin).textInputAutocapitalization(.never).keyboardType(.URL)
                SecureField("发布凭证", text: $token)
                Button("生成公开链接") { Task { await upload() } }.disabled(busy || token.isEmpty || link != nil)
                if let link {
                    ShareLink(link.absoluteString, item: link)
                    Button("撤回网页链接", role: .destructive) {
                        Task { await revoke(link) }
                    }.disabled(token.isEmpty || busy)
                    if let qr = qrCode(link) {
                        Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(height: 180)
                            .accessibilityLabel("模卡二维码")
                    }
                }
            }
            if !message.isEmpty { Text(message) }
        }
        .quickLookPreview($pdfPreview)
        .onAppear {
            if let key = receiptKey { link = UserDefaults.standard.url(forKey: key) }
        }
        .navigationTitle("分享模卡")
    }

    private var receiptKey: String? {
        profile.issued.map { "PublishedCard." + String($0.timeIntervalSince1970.bitPattern) }
    }

    private func qrCode(_ url: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        guard let output = filter.outputImage, let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    @MainActor private func revoke(_ url: URL) async {
        busy = true
        defer { busy = false }
        do {
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            guard status == 204 || status == 404 else { throw CastingError("撤回失败，请检查发布凭证。") }
            if let key = receiptKey { UserDefaults.standard.removeObject(forKey: key) }
            link = nil
            message = "网页已撤回。"
        } catch { message = error.localizedDescription }
    }

    @MainActor private func upload() async {
        guard let base = URL(string: origin.cleaned), let host = base.host,
              base.scheme == "https" || (base.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)),
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil else {
            message = "请填写 HTTPS 地址，本机模拟器可使用 http://localhost:8000。"; return
        }
        busy = true
        defer { busy = false }
        do {
            var request = URLRequest(url: base.appendingPathComponent("cards"))
            request.httpMethod = "POST"
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(WebCard(profile))
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 201 else { throw CastingError("发布失败，请检查凭证、照片大小与服务地址。") }
            struct Receipt: Decodable { let id: String }
            let receipt = try JSONDecoder().decode(Receipt.self, from: data)
            link = base.appendingPathComponent("cards").appendingPathComponent(receipt.id)
            if let key = receiptKey { UserDefaults.standard.set(link, forKey: key) }
            message = "已生成公开的模卡快照。"
        } catch { message = error.localizedDescription }
    }
}
