import Foundation

/// Where a widget tap should land in the app.
enum WidgetLink: String, Equatable {
    case looks
    case pro

    static let scheme = "paircompass"

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    init?(url: URL) {
        guard url.scheme == Self.scheme, let link = WidgetLink(rawValue: url.host() ?? "") else { return nil }
        self = link
    }
}
