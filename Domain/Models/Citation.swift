import Foundation

struct Citation: Codable, Hashable, Sendable, Identifiable {
    var id: Int
    var path: String
    var fileName: String
    var page: Int?
    var snippet: String
    var label: String { page.map { "\(fileName), p. \($0)" } ?? fileName }
}
