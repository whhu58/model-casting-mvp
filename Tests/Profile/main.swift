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
