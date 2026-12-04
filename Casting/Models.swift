import Foundation

enum PortfolioCategory: String, CaseIterable, Codable, Identifiable {
    case campaign = "品牌广告"
    case editorial = "杂志 / Editorial"
    case lookbook = "Lookbook"
    case ecommerce = "电商"
    case digitals = "Digitals"
    case creative = "创意 / Test"

    var id: Self { self }
}

struct Project: Identifiable, Codable {
    var id = UUID()
    var title = ""
    var brand = ""
    var category: PortfolioCategory = .campaign
    var photos: [Data] = []
}

struct ModelProfile: Codable {
    var name = ""
    var city = ""
    var bio = ""
    var measurements = ""
    var showMeasurements = false
    var projects: [Project] = []
    var coverProjectID: UUID?

    var publicationError: String? {
        guard !name.cleaned.isEmpty, !city.cleaned.isEmpty else { return "填写职业名和常驻城市。" }
        guard !projects.isEmpty else { return "至少添加一个作品项目。" }
        guard projects.allSatisfy({ !$0.title.cleaned.isEmpty && !$0.photos.isEmpty }) else {
            return "每个项目都需要标题和至少一张照片。"
        }
        return nil
    }

    var coverProject: Project? {
        projects.first(where: { $0.id == coverProjectID }) ?? projects.first
    }

    func publishedCopy() -> Self {
        var copy = self
        if !showMeasurements { copy.measurements = "" }
        return copy
    }
}

enum Compensation: String, CaseIterable, Codable, Identifiable {
    case paid = "付费"
    case collaboration = "互免 TFP"

    var id: Self { self }
}

enum RateUnit: String, CaseIterable, Codable, Identifiable {
    case hour = "小时"
    case halfDay = "半天"
    case day = "天"
    case project = "项目"

    var id: Self { self }
}

enum Currency: String, CaseIterable, Codable, Identifiable {
    case usd = "USD"
    case cny = "CNY"
    case eur = "EUR"

    var id: Self { self }
}

struct Casting: Identifiable, Codable {
    var id = UUID()
    var title = ""
    var publisher = ""
    var brand = ""
    var city = ""
    var remote = false
    var category: PortfolioCategory = .ecommerce
    var shootDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    var deadline = Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now
    var hours = ""
    var compensation: Compensation = .paid
    var amount = ""
    var currency: Currency = .usd
    var rateUnit: RateUnit = .halfDay
    var deliverables = ""
    var publicUse = true
    var usageChannels = ""
    var usageTerritory = ""
    var usageTerm = ""
    var summary = ""
    var question = ""
    var closed = false

    var acceptsApplications: Bool { !closed && deadline > .now }

    var rateLabel: String {
        compensation == .paid ? "\(currency.rawValue) \(amount.cleaned) / \(rateUnit.rawValue)" : compensation.rawValue
    }

    var publicationError: String? {
        guard !title.cleaned.isEmpty, !publisher.cleaned.isEmpty, remote || !city.cleaned.isEmpty else {
            return "填写标题、发布方和拍摄地点。"
        }
        guard let duration = Decimal(string: hours.cleaned, locale: .current),
              duration > 0, Self.numeric(hours) else { return "填写大于零的预计工时。" }
        guard deadline > .now, deadline < shootDate else { return "申请截止时间须在当前时间之后、拍摄之前。" }
        switch compensation {
        case .paid:
            guard let rate = Decimal(string: amount.cleaned, locale: .current),
                  rate > 0, Self.numeric(amount) else { return "填写有效的付费金额。" }
        case .collaboration:
            guard !deliverables.cleaned.isEmpty else { return "说明互免项目的交付内容。" }
        }
        if publicUse, [usageChannels, usageTerritory, usageTerm].contains(where: { $0.cleaned.isEmpty }) {
            return "填写成片使用渠道、地区和期限。"
        }
        return nil
    }

    private static func numeric(_ value: String) -> Bool {
        let separator = Locale.current.decimalSeparator ?? "."
        let escapedSeparator = NSRegularExpression.escapedPattern(for: separator)
        return value.cleaned.range(of: "^[0-9]+(" + escapedSeparator + "[0-9]+)?$", options: .regularExpression) != nil
    }

    static var example: Self {
        var casting = Casting()
        casting.title = "运动服饰电商拍摄"
        casting.publisher = "Northline Studio（演示）"
        casting.city = "Brooklyn, NY"
        casting.hours = "4"
        casting.amount = "600"
        casting.usageChannels = "品牌官网及自然社媒"
        casting.usageTerritory = "美国"
        casting.usageTerm = "3 个月"
        casting.summary = "拍摄秋季运动服饰的产品图和生活方式照片。"
        casting.question = "你能参加上面标明的拍摄日期吗？"
        return casting
    }
}

struct CastingApplication: Identifiable, Codable {
    var id = UUID()
    var castingID: UUID
    var profile: ModelProfile
    var selectedProjectID: UUID?
    var answer: String
    var note: String
    var submittedAt = Date.now
}

struct CastingState: Codable {
    var draft = ModelProfile()
    var published: ModelProfile?
    var castings: [Casting] = [.example]
    var applications: [CastingApplication] = []

    mutating func apply(castingID: UUID, projectID: UUID?, answer: String, note: String) throws {
        guard let casting = castings.first(where: { $0.id == castingID }), casting.acceptsApplications else {
            throw CastingError("这个机会已结束申请。")
        }
        guard let published else { throw CastingError("请先发布模卡。") }
        guard !applications.contains(where: { $0.castingID == castingID }) else {
            throw CastingError("你已经申请过这个机会。")
        }
        guard casting.question.cleaned.isEmpty || !answer.cleaned.isEmpty else {
            throw CastingError("请回答本次拍摄的问题。")
        }
        if let projectID, !published.projects.contains(where: { $0.id == projectID }) {
            throw CastingError("请重新选择已发布的项目。")
        }
        applications.append(CastingApplication(
            castingID: castingID, profile: published.publishedCopy(),
            selectedProjectID: projectID, answer: answer.cleaned, note: note.cleaned
        ))
    }
}

struct CastingError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension String {
    var cleaned: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
