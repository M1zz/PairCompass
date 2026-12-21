//
//  ClipInvite.swift
//  PairCompass · PairCompassClip
//
//  초대 링크 하나로 앱 없이 그 사람 쪽 화살표를 본다.
//  링크는 Apple 이 앱 클립마다 주는 기본 주소다. 앱이 깔려 있으면 앱이 그 코드로 바로 들어가고,
//  없으면 앱 클립이 열려 보낸 사람이 있는 쪽을 가리킨다(공개 DB 읽기만 — 앱 클립은 CloudKit 에 쓸 수 없다).
//  앱을 받아 처음 열면 앱 클립이 남겨 둔 코드로 바로 들어간다.
//

import Foundation

struct ClipInvite: Equatable {
    /// 그룹 코드 — `PairingCode` 8자.
    let code: String
    /// 보낸 사람의 자리(1...4). 화살표가 이 사람을 가리킨다. 모르면 nil.
    var slot: Int?
    /// 보낸 사람 이름. 화면에 "○○님이 마주보자고 해요" 로 쓴다.
    var name: String?

    static let clipBundleID = "com.devkoan.PairCompass.Clip"
    /// 앱 · 위젯과 같은 앱 그룹(`SharedStore.appGroup`). 앱 클립은 SharedStore 를 싣지 않아 이름을 적어 둔다.
    private static let group = "group.com.devkoan.PairCompass"
    private static let handoffKey = "clipInvite"

    init?(code: String, slot: Int? = nil, name: String? = nil) {
        let clean = PairingCode.sanitize(code)
        guard clean == code.uppercased(), PairingCode.isComplete(clean) else { return nil }
        self.code = clean
        self.slot = slot.flatMap { GroupSlot.all.contains($0) ? $0 : nil }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = trimmed.isEmpty ? nil : String(trimmed.prefix(Self.nameLimit))
    }

    static let nameLimit = 30

    /// 주소 이름(c · s · n)은 바꾸지 않는다. 코드가 맞지 않으면 nil.
    init?(url: URL?) {
        guard let url, url.host == "appclip.apple.com",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ key: String) -> String? { items.first { $0.name == key }?.value }
        guard let code = value("c"), code.count == PairingCode.length else { return nil }
        // 이름은 보낸 사람이 지은 글이라 길이를 자르고 줄바꿈 · 제어 문자를 뺀다.
        let name = value("n").flatMap { $0.count <= Self.nameLimit * 2 ? $0 : nil }
            .map { String($0.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }) }
        self.init(code: code, slot: value("s").flatMap(Int.init), name: name)
    }

    var url: URL {
        var parts = URLComponents(string: "https://appclip.apple.com/id")!
        var items = [URLQueryItem(name: "p", value: Self.clipBundleID), URLQueryItem(name: "c", value: code)]
        if let slot { items.append(URLQueryItem(name: "s", value: String(slot))) }
        if let name { items.append(URLQueryItem(name: "n", value: name)) }
        parts.queryItems = items
        return parts.url!
    }

    // MARK: 앱 클립 → 앱

    /// 앱 클립이 담아 둔다 — 앱을 받아 처음 열면 이 코드로 바로 들어간다.
    func keepForApp() {
        UserDefaults(suiteName: Self.group)?.set(url.absoluteString, forKey: Self.handoffKey)
    }

    /// 앱이 한 번 꺼내 간다.
    static func takeFromClip() -> ClipInvite? {
        guard let defaults = UserDefaults(suiteName: Self.group),
              let text = defaults.string(forKey: handoffKey) else { return nil }
        defaults.removeObject(forKey: handoffKey)
        return ClipInvite(url: URL(string: text))
    }
}
