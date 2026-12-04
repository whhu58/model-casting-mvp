import Foundation

var p = ModelProfile()
p.name = "Test"
p.city = "Boston"
p.email = "agent@example.com"
var project = Project()
project.title = "Editorial"
project.photos = [Data([1])]
p.projects = [project]
precondition(p.publicationError != nil)
p.birthday = "2000-02-30"
precondition(p.publicationError != nil)
p.birthday = "2999-01-01"
precondition(p.publicationError != nil)
p.birthday = "2000-02-29"
p.waistCM = "70.5"
p.hipsCM = "90"
p.shoeSize = "38.5"
precondition(p.publicationError == nil)
let hidden = p.publishedCopy()
precondition(hidden.birthday == nil && hidden.waistCM == nil && hidden.hipsCM == nil && hidden.shoeSize == nil)
p.showMeasurements = true
p.showShoes = true
precondition(p.publishedCopy().sizeLine.contains("腰围 70.5 cm"))
precondition(p.publishedCopy().sizeLine.contains("EU 38.5"))
precondition(p.publishedCopy().birthday == nil)
p.waistCM = "-1"
precondition(p.publicationError != nil)
p.waistCM = nil
p.shoeSystem = "unknown"
precondition(p.publicationError != nil)
let historical = try JSONDecoder().decode(ModelProfile.self, from: Data(#"{"name":"Old","city":"NY","bio":"","measurements":"","showMeasurements":false,"projects":[]}"#.utf8))
precondition(historical.birthday == nil)

let oldState = try JSONDecoder().decode(CastingState.self, from: Data(#"{"draft":{"name":"Old","city":"NY","bio":"","measurements":"","showMeasurements":false,"projects":[]},"castings":[],"applications":[]}"#.utf8))
precondition(oldState.posts == nil)
var post = ModelPost(kind: .casting, author: " Lin ", city: "  New York ", categories: [.editorial], amount: "800.50")
let saved = try post.checked()
precondition(saved.city == "New York" && saved.author == "Lin" && saved.formattedRate == "USD 800.50 / 天")
var casting = Casting()
casting.category = .editorial
post.availableFrom = casting.shootDate
post.availableUntil = casting.shootDate
precondition(post.matches(casting))
casting.category = .campaign
precondition(!post.matches(casting))
post.amount = "-3"
do {
    _ = try post.checked()
    preconditionFailure("Negative quote accepted")
} catch is CastingError {}
post.amount = ""
post.availableUntil = Calendar.current.date(byAdding: .day, value: -1, to: casting.shootDate)
do {
    _ = try post.checked()
    preconditionFailure("Reversed dates accepted")
} catch is CastingError {}

var preferences = CastingPreferences()
preferences.categories = [.campaign]
preferences.city = "Boston"
casting.city = "Boston, MA"
casting.remote = false
precondition(preferences.matches(casting))
preferences.remoteOnly = true
precondition(!preferences.matches(casting))
var matchingProfile = ModelProfile()
matchingProfile.city = "Boston"
var matchingProject = Project()
matchingProject.category = .campaign
matchingProject.photos = [Data([1])]
matchingProfile.projects = [matchingProject]
precondition(matchingProfile.castingMatchReasons(casting).count == 2)
matchingProfile.projects[0].isPrivate = true
precondition(matchingProfile.castingMatchReasons(casting) == ["符合常驻城市"])

var workflow = CastingState()
let defaultID = UUID()
let variantID = UUID()
var baseProfile = ModelProfile()
baseProfile.cardName = "Default"
baseProfile.issued = Date(timeIntervalSince1970: 1)
workflow.release(baseProfile, for: defaultID)
var variantProfile = baseProfile
variantProfile.cardName = "Editorial"
variantProfile.issued = Date(timeIntervalSince1970: 2)
workflow.release(variantProfile, for: variantID)
precondition(workflow.published?.cardName == "Default")
precondition(workflow.releases?[variantID]?.cardName == "Editorial")
try workflow.makeDefault(variantID)
precondition(workflow.published?.cardName == "Editorial")
