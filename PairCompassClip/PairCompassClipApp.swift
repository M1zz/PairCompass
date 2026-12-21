//
//  PairCompassClipApp.swift
//  PairCompassClip
//
//  초대 링크를 누르면 앱 없이 열린다. 보낸 사람이 있는 쪽을 화살표로 가리킨다 (→ ClipInvite.swift).
//  앱 클립은 CloudKit 공개 DB 를 읽기만 할 수 있어서 내 위치는 보내지 않는다 —
//  그래서 서로 마주보기는 앱을 받은 뒤부터다. 앱은 처음 열 때 이 코드로 바로 들어간다.
//

import CloudKit
import StoreKit
import SwiftUI

@main
struct PairCompassClipApp: App {
    @State private var invite: ClipInvite?

    var body: some Scene {
        WindowGroup {
            ClipView(invite: invite)
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { open($0.webpageURL) }
                .onOpenURL { open($0) }
                #if DEBUG
                // 시뮬레이터에서 링크를 흉내 낼 때(`_XCAppClipURL`) — simctl 로 띄우면 시스템이 넘겨 주지 않는다.
                .onAppear { open(ProcessInfo.processInfo.environment["_XCAppClipURL"].flatMap(URL.init(string:))) }
                #endif
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
    }

    private func open(_ url: URL?) {
        guard let found = ClipInvite(url: url) else { return }
        invite = found
        found.keepForApp()
    }
}

struct ClipView: View {
    let invite: ClipInvite?
    @State private var location = LocationService()
    @State private var sender: BeaconSnapshot?
    @State private var lookedUp = false
    @State private var unreachable = false
    @State private var showsStore = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text(title)
                    .font(.title.bold())
                    .padding(.top, 32)
                dial
                Text(caption)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                if let code = invite?.code {
                    Text(verbatim: PairingCode.formatted(code))
                        .font(.title3.monospaced().bold())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("초대 코드") + Text(verbatim: " " + code))
                }
                Text("앱을 받으면 이 코드로 바로 이어져요. 그때부터 서로의 쪽을 함께 가리켜요.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.08, blue: 0.18), Color(red: 0.03, green: 0.03, blue: 0.06)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Button { showsStore = true } label: {
                Label("앱 받고 바로 이어지기", systemImage: "arrow.down.circle.fill")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(maxWidth: 480)
            .padding(24)
        }
        .appStoreOverlay(isPresented: $showsStore) { SKOverlay.AppClipConfiguration(position: .bottom) }
        .task(id: invite?.code) { await lookUp() }
        .onAppear {
            location.requestAuthorization()
            location.start()
        }
    }

    private var name: String? { invite?.name ?? sender?.displayName.nilIfEmpty }

    private var title: LocalizedStringKey {
        if let name { return "\(name)님이 마주보자고 해요" }
        return "마주보자는 초대가 왔어요"
    }

    /// 그 사람 쪽 각도: 화면 위가 내가 보는 쪽. 나침반이 없으면 위가 북쪽.
    private var needle: Double? {
        guard let me = location.location?.coordinate, let sender else { return nil }
        return Geo.normalized(Geo.bearing(from: me, to: sender.coordinate) - (location.heading ?? 0))
    }

    private var caption: LocalizedStringKey {
        guard invite != nil else { return "받은 링크를 열면 그 사람이 있는 쪽을 가리켜요" }
        guard let sender else {
            if lookedUp { return "아직 위치를 나누고 있지 않아요" }
            return unreachable ? "지금은 찾을 수 없어요. 잠시 뒤 다시 찾아볼게요." : "찾는 중이에요"
        }
        guard let me = location.location?.coordinate else {
            return location.authorizationStatus == .denied || location.authorizationStatus == .restricted
                ? "위치를 허용하면 그 사람 쪽을 가리켜요" : "내 위치를 찾는 중이에요"
        }
        let distance = Geo.formattedDistance(Geo.distance(from: me, to: sender.coordinate))
        return location.heading == nil ? "\(distance) 떨어져 있어요 · 위가 북쪽" : "\(distance) 떨어져 있어요"
    }

    private var dial: some View {
        let color = sender.map { GroupSlot.color(for: $0.slot) } ?? .orange
        return ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 2)
            Image(systemName: "location.north.fill")
                .font(.system(size: 96))
                .foregroundStyle(needle == nil ? Color.white.opacity(0.25) : color)
                .rotationEffect(.degrees(needle ?? 0))
                .animation(.easeOut(duration: 0.25), value: needle)
        }
        .frame(width: 240, height: 240)
        .accessibilityHidden(true)
    }

    /// 보낸 사람의 자리를 공개 DB 에서 읽는다 — 앱 클립은 읽기만 한다. 30초마다 다시 본다.
    private func lookUp() async {
        guard let invite else { return }
        let database = CKContainer(identifier: "iCloud.com.devkoan.PairCompass").publicCloudDatabase
        while !Task.isCancelled {
            do {
                let beacons = try await BeaconSnapshot.fetchGroup(code: invite.code, from: database)
                sender = beacons.first { $0.slot == invite.slot } ?? beacons.first
                lookedUp = true
            } catch {
                unreachable = true
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
