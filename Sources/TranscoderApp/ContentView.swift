import SwiftUI
import UniformTypeIdentifiers
import TranscoderCore

private let ffmpegPath: String?  = FFmpegLocator.locate(binaryName: "ffmpeg", bundleResourcePath: Bundle.main.resourcePath)
private let ffprobePath: String? = FFmpegLocator.locate(binaryName: "ffprobe", bundleResourcePath: Bundle.main.resourcePath)

struct ContentView: View {
    @State private var phase: Phase = .idle
    @State private var targeted = false

    enum Phase { case idle, working(info: String, progress: Double?), done(String), failed(String) }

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

        case .working(let info, let progress):
            if let progress {
                ProgressView(value: progress, total: 1.0)
                    .progressViewStyle(.linear)
                    .frame(width: 200)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().scaleEffect(1.4)
            }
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

        phase = .working(info: "Detecting…", progress: nil)
        do {
            let probe    = try await ffprobe(src, ffprobePath: ffprobePath)
            let audio    = probe.streams.first { $0.codec_type == "audio" }
            let channels = audio?.channels ?? 2
            let audioTag = channels > 2 ? "\(channels)ch → DPLII stereo" : "stereo"

            let (args, outName) = buildArgs(src: src, streams: probe.streams)
            let info = "\(src.lastPathComponent)\n\(audioTag)"
            phase = .working(info: info, progress: probe.duration == nil ? nil : 0)

            try await ffmpeg(args: args, ffmpegPath: ffmpegPath, durationSeconds: probe.duration) { fraction in
                Task { @MainActor in
                    phase = .working(info: info, progress: fraction)
                }
            }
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

private struct ProbeResult {
    let streams: [Stream]
    let duration: Double?
}

private func ffprobe(_ url: URL, ffprobePath: String) async throws -> ProbeResult {
    let json = try await capture(ffprobePath, [
        "-v", "quiet", "-print_format", "json", "-show_streams", "-show_format", url.path
    ])
    struct Format: Decodable { let duration: String? }
    struct W: Decodable { let streams: [Stream]; let format: Format? }
    let decoded = try JSONDecoder().decode(W.self, from: Data(json.utf8))
    return ProbeResult(streams: decoded.streams, duration: decoded.format?.duration.flatMap(Double.init))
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

/// Accumulates chunks from a pipe's readabilityHandler and hands back
/// complete newline-terminated lines. A reference type (rather than a
/// captured `var`) so the handler closure -- invoked repeatedly on a
/// background queue -- has a single, unambiguous owner for the mutable
/// buffer state.
private final class LineBuffer {
    private var buffer = ""

    func appendAndDrainLines(_ chunk: String) -> [String] {
        buffer += chunk
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: "\n") {
            lines.append(String(buffer[buffer.startIndex..<newline]))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        return lines
    }
}

private func ffmpeg(
    args: [String],
    ffmpegPath: String,
    durationSeconds: Double?,
    onProgress: @escaping (Double) -> Void
) async throws {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpegPath)
        // -progress pipe:1 emits machine-readable key=value progress lines to
        // stdout; -nostats suppresses ffmpeg's normal human-readable stats
        // line so stdout carries only the progress records.
        p.arguments = args + ["-progress", "pipe:1", "-nostats"]
        p.standardError  = FileHandle.nullDevice

        let progressPipe = Pipe()
        p.standardOutput = progressPipe
        let lineBuffer = LineBuffer()
        progressPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            for line in lineBuffer.appendAndDrainLines(chunk) {
                let parts = line.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "out_time_us":
                    if let outUs = Double(parts[1]), let total = durationSeconds, total > 0 {
                        onProgress(min(1.0, max(0.0, outUs / (total * 1_000_000))))
                    }
                case "progress" where parts[1] == "end":
                    onProgress(1.0)
                default:
                    break
                }
            }
        }

        p.terminationHandler = { proc in
            progressPipe.fileHandleForReading.readabilityHandler = nil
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
