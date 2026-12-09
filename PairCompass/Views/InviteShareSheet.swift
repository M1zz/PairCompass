import AVFoundation
import SwiftUI

/// "코드 보내기": the same invitation as a picture, plain text or a short clip.
/// Every form carries the code and the App Store link.
struct InviteShareSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// `-InviteKind text|video` starts on that tab, for a screenshot.
    @State private var kind = Kind(launchArgument: UserDefaults.standard.string(forKey: "InviteKind"))
    @State private var video: URL?
    @State private var videoFailed = false

    enum Kind: CaseIterable, Identifiable {
        case image, text, video
        var id: Self { self }

        init(launchArgument: String?) {
            switch launchArgument {
            case "text": self = .text
            case "video": self = .video
            default: self = .image
            }
        }

        var title: LocalizedStringKey {
            switch self {
            case .image: "이미지"
            case .text: "글"
            case .video: "동영상"
            }
        }
    }

    private var code: String { model.formattedGroupCode }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Picker("보낼 모양", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                preview
                    .frame(maxHeight: .infinity)

                shareButton
            }
            .padding(20)
            .navigationTitle("초대 보내기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .task(id: kind) {
                guard kind == .video, video == nil else { return }
                do { video = try await InviteVideo.make(code: code) } catch { videoFailed = true }
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch kind {
        case .text:
            Text(model.shareMessage)
                .font(.body)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.08)))
        case .image:
            fitted(InviteCard(code: code))
        case .video:
            // The same animation the clip is made from, playing on a loop.
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: InviteVideo.seconds + 1)
                fitted(InviteCard(code: code, progress: min(t / InviteVideo.seconds, 1)))
            }
        }
    }

    private func fitted(_ card: InviteCard) -> some View {
        card
            .scaleEffect(320 / InviteCard.side)
            .frame(width: 320, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 28))
    }

    @ViewBuilder
    private var shareButton: some View {
        switch kind {
        case .text:
            ShareLink(item: model.shareMessage) { shareLabel }
        case .image:
            let image = InviteCard.image(code: code)
            ShareLink(item: image, message: Text(model.shareMessage),
                      preview: SharePreview(Text("서로나침반 초대"), image: image)) { shareLabel }
        case .video:
            if let video {
                ShareLink(item: video, message: Text(model.shareMessage),
                          preview: SharePreview(Text("서로나침반 초대"))) { shareLabel }
            } else if videoFailed {
                Text("동영상을 만들지 못했어요. 이미지나 글로 보내 주세요.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView("동영상 만드는 중")
                    .frame(height: 50)
            }
        }
    }

    private var shareLabel: some View {
        Label("보내기", systemImage: "square.and.arrow.up")
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Capsule().fill(Color.orange))
            .foregroundStyle(.white)
    }
}

/// The invitation card: an arrow that turns to face you, then beats.
/// `progress` 0...1 drives the clip; 1 is the still picture.
struct InviteCard: View {
    let code: String
    var progress: Double = 1

    static let side: CGFloat = 360

    var body: some View {
        let turn = min(progress / 0.55, 1)
        let eased = 1 - pow(1 - turn, 3)
        let beat = max(0, (progress - 0.55) / 0.45)
        let ring = beat >= 1 ? 1 : (beat * 2).truncatingRemainder(dividingBy: 1)

        ZStack {
            LinearGradient(colors: [Color(red: 0.12, green: 0.08, blue: 0.18), Color(red: 0.03, green: 0.03, blue: 0.06)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 18) {
                Text("우리 서로 마주봐요")
                    .font(.system(size: 26, weight: .bold))
                ZStack {
                    Circle()
                        .stroke(.white.opacity(0.12), lineWidth: 2)
                    Circle()
                        .stroke(Color.orange.opacity(beat > 0 ? 0.7 * (1 - ring) : 0), lineWidth: 3)
                        .scaleEffect(1 + 0.4 * ring)
                    Image(systemName: "location.north.fill")
                        .font(.system(size: 62))
                        .foregroundStyle(.orange)
                        .rotationEffect(.degrees(150 * (1 - eased)))
                        .scaleEffect(1 + 0.08 * sin(ring * .pi))
                }
                .frame(width: 140, height: 140)
                VStack(spacing: 6) {
                    Text("서로나침반에서 이 코드를 입력해 주세요")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(code)
                        .font(.system(size: 34, weight: .bold, design: .monospaced))
                }
                Text("서로나침반")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
            }
            .foregroundStyle(.white)
            .padding(24)
        }
        .frame(width: Self.side, height: Self.side)
    }

    @MainActor
    static func cgImage(code: String, progress: Double = 1, pixels: CGFloat = 1080) -> CGImage? {
        let renderer = ImageRenderer(content: InviteCard(code: code, progress: progress))
        renderer.scale = pixels / side
        return renderer.cgImage
    }

    @MainActor
    static func image(code: String) -> Image {
        guard let cg = cgImage(code: code) else { return Image(systemName: "location.north.fill") }
        return Image(decorative: cg, scale: 1)
    }
}

/// A four-second square clip of the card, written once per code.
enum InviteVideo {
    static let seconds = 4.0
    private static let fps: Int32 = 30
    private static let pixels = 1080

    @MainActor
    static func make(code: String) async throws -> URL {
        let name = code.filter { $0.isLetter || $0.isNumber }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PairCompass-\(name).mp4")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let partial = url.deletingPathExtension().appendingPathExtension("partial.mp4")
        try? FileManager.default.removeItem(at: partial)
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: pixels, AVVideoHeightKey: pixels,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: pixels, kCVPixelBufferHeightKey as String: pixels,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        // The last half second holds the finished card.
        let frames = Int((seconds + 0.5) * Double(fps))
        let moving = Int(seconds * Double(fps))
        for frame in 0..<frames {
            try Task.checkCancellation()
            let progress = min(Double(frame) / Double(moving - 1), 1)
            guard let cg = InviteCard.cgImage(code: code, progress: progress, pixels: CGFloat(pixels)),
                  let buffer = pixelBuffer(cg, pool: adaptor.pixelBufferPool) else { continue }
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
            await Task.yield()
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        try FileManager.default.moveItem(at: partial, to: url)
        return url
    }

    private static func pixelBuffer(_ image: CGImage, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        guard let pool else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                      width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }
}
