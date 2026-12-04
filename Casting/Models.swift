import Foundation

enum PortfolioCategory: String, CaseIterable, Codable, Identifiable {
    case campaign = "品牌广告"
    case editorial = "杂志 / Editorial"
    case lookbook = "Lookbook"
    case ecommerce = "电商"
    case digitals = "Digitals"
    case runway = "秀场"
    case creative = "创意 / Test"

    var id: Self { self }
}

struct Project: Identifiable, Codable {
    var id = UUID()
    var title = ""
    var brand = ""
    var category: PortfolioCategory = .campaign
    var role: String?
    var year: String?
    var credit: String?
    var source: String?
    var tags: String?
    var takenOn: Date?
    var isPrivate: Bool?
    var photos: [Data] = []

    var byline: String {
        [brand, category.rawValue, year, role, credit].compactMap { $0?.cleaned }
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct ModelProfile: Codable {
    var name = ""
    var city = ""
    var bio = ""
    var measurements = ""
    var showMeasurements = false
    var projects: [Project] = []
    var coverProjectID: UUID?
    var email: String?
    var heightValue: String?
    var heightUnit: String?
    var birthday: String?
    var waistCM: String?
    var hipsCM: String?
    var shoeSize: String?
    var shoeSystem: String?
    var showShoes: Bool?
    var cardName: String?
    var layout: String?
    mutating func changeHeightUnit(to newUnit: String) {
        let current = heightUnit ?? "cm"
        guard current != newUnit else { return }
        if let raw = heightValue, let value = Double(raw), value.isFinite {
            let converted = newUnit == "cm" ? value * 2.54 : value / 2.54
            heightValue = String(format: "%.2f", converted)
        }
        heightUnit = newUnit
    }

    static var dayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }

    var issued: Date?
    var imageOrder: [PublishedPhoto]?

    var sizeLine: String {
        var parts = [String]()
        if showMeasurements {
            if let h = heightValue, !h.cleaned.isEmpty { parts.append("身高 " + h + " " + (heightUnit ?? "cm")) }
            if let waistCM, !waistCM.cleaned.isEmpty { parts.append("腰围 " + waistCM + " cm") }
            if let hipsCM, !hipsCM.cleaned.isEmpty { parts.append("臀围 " + hipsCM + " cm") }
            if !measurements.cleaned.isEmpty { parts.append(measurements) }
        }
        if showShoes == true, let shoeSize, !shoeSize.cleaned.isEmpty {
            parts.append("鞋码 " + (shoeSystem ?? "EU") + " " + shoeSize)
        }
        return parts.joined(separator: " · ")
    }

    var publicationError: String? {
        guard !name.cleaned.isEmpty, !city.cleaned.isEmpty else { return "填写职业名和常驻城市。" }
        guard let email, email.cleaned.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else { return "请填写有效的商务邮箱。" }
        guard let birthday, let date = Self.dayFormatter.date(from: birthday),
              Self.dayFormatter.string(from: date) == birthday, birthday <= Self.dayFormatter.string(from: .now) else {
            return "请填写有效生日，日期不能晚于今天。"
        }
        for (label, value) in [("身高", heightValue), ("腰围", waistCM), ("臀围", hipsCM), ("鞋码", shoeSize)] {
            guard let raw = value?.cleaned, !raw.isEmpty else { continue }
            guard raw.range(of: #"^[0-9]+([.][0-9]{1,2})?$"#, options: .regularExpression) != nil,
                  let n = Double(raw), n.isFinite, n > 0 else { return label + "请填写正数，最多两位小数。" }
        }
        if let shoeSize, !shoeSize.cleaned.isEmpty, !["EU", "US", "UK"].contains(shoeSystem ?? "EU") {
            return "请选择 EU、US 或 UK 鞋码体系。"
        }
        for p in projects {
            if let year = p.year, !year.cleaned.isEmpty, year.range(of: #"^[0-9]{4}$"#, options: .regularExpression) == nil { return "项目年份须为四位数字。" }
        }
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
        copy.birthday = nil
        if !showMeasurements { copy.waistCM = nil; copy.hipsCM = nil; copy.measurements = ""; copy.heightValue = nil; copy.heightUnit = nil }
        if showShoes != true { copy.shoeSize = nil; copy.shoeSystem = nil }
        copy.projects.removeAll { $0.isPrivate == true }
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

enum ModelPostKind: String, CaseIterable, Codable, Identifiable {
    case update = "职业动态"
    case availability = "城市档期"
    case casting = "寻找拍摄"

    var id: Self { self }
}

struct ModelPost: Identifiable, Codable {
    var id = UUID()
    var kind: ModelPostKind = .update
    var author = ""
    var message = ""
    var city = ""
    var availableFrom: Date?
    var availableUntil: Date?
    var categories: Set<PortfolioCategory> = []
    var amount = ""
    var currency: Currency = .usd
    var rateUnit: RateUnit = .day
    var createdAt = Date.now
    var photos: [Data]?

    var formattedRate: String? {
        amount.cleaned.isEmpty ? nil : "\(currency.rawValue) \(amount.cleaned) / \(rateUnit.rawValue)"
    }

    func checked(calendar: Calendar = .current) throws -> Self {
        var post = self
        post.author = author.cleaned
        post.message = message.cleaned
        post.city = city.cleaned
        post.availableFrom = availableFrom.map { calendar.startOfDay(for: $0) }
        post.availableUntil = availableUntil.map { calendar.startOfDay(for: $0) }
        post.amount = amount.cleaned.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        guard !post.author.isEmpty, post.author.count <= 100 else {
            throw CastingError("请输入 1–100 字的发布姓名。")
        }
        guard post.message.count <= 1000 else { throw CastingError("正文最多 1000 字。") }
        let attachments = post.photos ?? []
        guard attachments.count <= 3, attachments.allSatisfy({
            $0.count <= 100_000 && $0.starts(with: [0xff, 0xd8, 0xff])
        }) else { throw CastingError("每条动态最多三张照片，单张最多 100 KB。") }
        if kind == .update {
            guard !post.message.isEmpty || !attachments.isEmpty else { throw CastingError("请填写正文或添加照片。") }
            post.city = ""
            post.availableFrom = nil
            post.availableUntil = nil
        } else {
            guard !post.city.isEmpty, post.city.count <= 100 else {
                throw CastingError("请输入 1–100 字的活动城市。")
            }
            if let start = post.availableFrom, let end = post.availableUntil,
               calendar.compare(start, to: end, toGranularity: .day) == .orderedDescending {
                throw CastingError("档期结束日不能早于开始日。")
            }
        }
        if kind == .casting {
            guard !categories.isEmpty else { throw CastingError("请至少选择一种拍摄类型。") }
            if !post.amount.isEmpty {
                guard post.amount.range(of: #"^[0-9]+([.][0-9]{1,2})?$"#, options: .regularExpression) != nil,
                      let amount = Decimal(string: post.amount, locale: Locale(identifier: "en_US_POSIX")), amount > 0 else {
                    throw CastingError("意向报价须为正数，最多两位小数。")
                }
            }
        } else {
            post.categories = []
            post.amount = ""
        }
        return post
    }

    func matches(_ casting: Casting, calendar: Calendar = .current) -> Bool {
        guard categories.isEmpty || categories.contains(casting.category) else { return false }
        if let availableFrom, calendar.compare(casting.shootDate, to: availableFrom, toGranularity: .day) == .orderedAscending { return false }
        if let availableUntil, calendar.compare(casting.shootDate, to: availableUntil, toGranularity: .day) == .orderedDescending { return false }
        return true
    }
}

struct CastingPreferences: Codable {
    var city = ""
    var categories: Set<PortfolioCategory> = []
    var paidOnly = false
    var remoteOnly = false

    var isSet: Bool {
        !city.cleaned.isEmpty || !categories.isEmpty || paidOnly || remoteOnly
    }

    func matches(_ casting: Casting) -> Bool {
        isSet &&
        (city.cleaned.isEmpty || casting.city.localizedCaseInsensitiveContains(city.cleaned)) &&
        (categories.isEmpty || categories.contains(casting.category)) &&
        (!paidOnly || casting.compensation == .paid) &&
        (!remoteOnly || casting.remote)
    }
}

extension ModelProfile {
    func castingMatchReasons(_ casting: Casting) -> [String] {
        var reasons = [String]()
        if projects.contains(where: { $0.isPrivate != true && $0.category == casting.category && !$0.photos.isEmpty }) {
            reasons.append("作品含" + casting.category.rawValue)
        }
        if !casting.remote, !city.cleaned.isEmpty, casting.city.localizedCaseInsensitiveContains(city.cleaned) {
            reasons.append("符合常驻城市")
        }
        return reasons
    }
}

struct CastingState: Codable {
    var posts: [ModelPost]?
    var castingPreferences: CastingPreferences?
    var draft = ModelProfile()
    var published: ModelProfile?
    var castings: [Casting] = [.example]
    var applications: [CastingApplication] = []
    var editions: [CardEdition]?
    var activeEdition: UUID?
    var defaultEditionID: UUID?
    var releases: [UUID: ModelProfile]?


    mutating func release(_ profile: ModelProfile, for editionID: UUID) {
        var snapshots = releases ?? [:]
        if defaultEditionID == nil {
            let previous = published?.issued
            defaultEditionID = previous.flatMap { date in
                snapshots.first { $0.value.issued == date }?.key
            } ?? editionID
        }
        snapshots[editionID] = profile
        releases = snapshots
        if defaultEditionID == editionID { published = profile }
    }

    mutating func makeDefault(_ editionID: UUID) throws {
        guard let release = releases?[editionID] else { throw CastingError("请先发布这个版本。") }
        defaultEditionID = editionID
        published = release
    }

    mutating func apply(castingID: UUID, editionID: UUID? = nil, projectID: UUID?, answer: String, note: String) throws {
        guard let casting = castings.first(where: { $0.id == castingID }), casting.acceptsApplications else {
            throw CastingError("这个机会已结束申请。")
        }
        let selected = editionID.flatMap { releases?[$0] }
        guard let published = editionID == nil ? published : selected else { throw CastingError("请先发布模卡。") }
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

struct CardEdition: Identifiable, Codable {
    var id = UUID()
    var name = "通用模卡"
    var layout = "经典双面卡"
    var includeSizes: Bool?
    var picks: [CardPick] = []
}

struct CardPick: Identifiable, Codable {
    var id = UUID()
    var projectID: UUID
    var digest: String
    var focus = "原图"
}

struct PublishedPhoto: Identifiable, Codable {
    var id: UUID
    var projectID: UUID
    var index: Int
}
