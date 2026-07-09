import SwiftUI
import UniformTypeIdentifiers
import TranscoderCore

private let ffmpegPath: String?  = FFmpegLocator.locate(binaryName: "ffmpeg", bundleResourcePath: Bundle.main.resourcePath)
private let ffprobePath: String? = FFmpegLocator.locate(binaryName: "ffprobe", bundleResourcePath: Bundle.main.resourcePath)

struct ContentView: View {
    @State private var phase: Phase = .idle
    @State private var targeted = false

    enum Phase { case idle, working(String), done(String), failed(String) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16)
                .fill(targeted
                    ? Color.accentColor.opacity(0.12)
                    : Color(NSColor.controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(
                            targeted ? Color.accentColor : Color.secondary.opacity(0.3),
                            style: StrokeStyle(lineWidth: 2, dash: [8])
                        )
                )

            VStack(spacing: 14) {
                phaseContent
            }
            .padding(24)
        }
        .frame(width: 300, height: 240)
        .padding()
        .animation(.easeInOut(duration: 0.15), value: targeted)
        .onDrop(of: [.fileURL], isTargeted: $targeted, perform: handleDrop)
        .onTapGesture { if case .idle = phase {} else { phase = .idle } }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch phase {
        case .idle:
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Drop video here")
                .font(.headline)
                .foregroundStyle(.secondary)

        case .working(let info):
            ProgressView().scaleEffect(1.4)
            Text(info)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

        case .done(let name):
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text(name)
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("tap to reset")
                .font(.caption2)
                .foregroundStyle(.tertiary)

        case .failed(let msg):
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.red)
            Text(msg)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.red)
            Text("tap to reset")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { await transcode(url) }
        }
        return true
    }

    @MainActor
    func transcode(_ src: URL) async {
        guard let ffmpegPath, let ffprobePath else {
            phase = .failed("ffmpeg not found\nThis build is missing its bundled ffmpeg — try reinstalling the app.")
            return
        }

        _ = src.startAccessingSecurityScopedResource()
        defer { src.stopAccessingSecurityScopedResource() }

        phase = .working("Detecting…")
        do {
            let streams  = try await ffprobe(src, ffprobePath: ffprobePath)
            let audio    = streams.first { $0.codec_type == "audio" }
            let channels = audio?.channels ?? 2
            let audioTag = channels > 2 ? "\(channels)ch → DPLII stereo" : "stereo"

            let (args, outName) = buildArgs(src: src, streams: streams)
            phase = .working("\(src.lastPathComponent)\n\(audioTag)")

            try await ffmpeg(args: args, ffmpegPath: ffmpegPath)
            phase = .done(outName)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

// MARK: - ffprobe / ffmpeg

private struct Stream: Decodable {
    let codec_type: String
    let codec_name: String?
    let channels: Int?
}

private func ffprobe(_ url: URL, ffprobePath: String) async throws -> [Stream] {
    let json = try await capture(ffprobePath, [
        "-v", "quiet", "-print_format", "json", "-show_streams", url.path
    ])
    struct W: Decodable { let streams: [Stream] }
    return try JSONDecoder().decode(W.self, from: Data(json.utf8)).streams
}

private func buildArgs(src: URL, streams: [Stream]) -> (args: [String], outName: String) {
    let video    = streams.first { $0.codec_type == "video" }
    let audio    = streams.first { $0.codec_type == "audio" }
    let channels = audio?.channels ?? 2
    let isH264   = video?.codec_name == "h264"

    let stem    = src.deletingPathExtension().lastPathComponent
    let ext     = src.pathExtension.lowercased()
    let outName = ext == "mp4" ? "\(stem)_transcode.mp4" : "\(stem).mp4"
    let outPath = src.deletingLastPathComponent().appendingPathComponent(outName).path

    var args = ["-hwaccel", "videotoolbox", "-i", src.path, "-map", "0:v:0", "-map", "0:a:0"]
    args += isH264
        ? ["-c:v", "copy"]
        : ["-c:v", "h264_videotoolbox", "-b:v", "6000k", "-tag:v", "avc1", "-g", "48"]
    args += ["-c:a", "aac", "-b:a", "192k"]
    if channels > 2 { args += ["-ac", "2", "-af", "aresample=matrix_encoding=dplii"] }
    args += ["-movflags", "+faststart", outPath]
    return (args, outName)
}

private func ffmpeg(args: [String], ffmpegPath: String) async throws {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpegPath)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError  = FileHandle.nullDevice
        p.terminationHandler = { proc in
            if proc.terminationStatus == 0 {
                cont.resume()
            } else {
                cont.resume(throwing: NSError(
                    domain: "transcode", code: Int(proc.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: "ffmpeg exited \(proc.terminationStatus)"]
                ))
            }
        }
        do { try p.run() } catch { cont.resume(throwing: error) }
    }
}

private func capture(_ exe: String, _ args: [String]) async throws -> String {
    try await withCheckedThrowingContinuation { cont in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError  = FileHandle.nullDevice
        p.terminationHandler = { proc in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard proc.terminationStatus == 0 else {
                cont.resume(throwing: NSError(
                    domain: "transcode", code: Int(proc.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: "ffprobe failed"]
                ))
                return
            }
            cont.resume(returning: String(data: data, encoding: .utf8) ?? "")
        }
        do { try p.run() } catch { cont.resume(throwing: error) }
    }
}
