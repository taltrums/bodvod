@preconcurrency import AVFoundation
import BodVodCore
import CoreVideo
import ImageIO
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Turning a card into something to share: a still image, the animated story video, a
// transparent sticker on the clipboard, or your own video with the numbers laid over
// it. All of it happens on the phone; files go to a temporary folder, emptied at the
// start of every share, and nowhere else until you send them.

enum ShareExportError: LocalizedError {
    case couldNotRender
    case couldNotWrite
    case noVideoInFile

    var errorDescription: String? {
        switch self {
        case .couldNotRender: "The card could not be drawn."
        case .couldNotWrite: "The video could not be written."
        case .noVideoInFile: "That file has no video in it."
        }
    }
}

enum ShareFiles {
    /// Where everything made for a share goes.
    static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("BodVod-Share", isDirectory: true)
    }

    /// A new file, in a folder of its own: a file already handed to the share sheet is
    /// never overwritten by the next one, and the name is what the recipient sees.
    static func temporaryURL(named name: String) -> URL {
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: protection
        )
        return directory.appendingPathComponent(name)
    }

    /// Everything made for earlier shares. Called when a new share begins.
    static func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The store's own class: files made in the folder inherit it, so a picture or clip
    /// is unreadable once the phone locks, like the log it came from.
    private static var protection: [FileAttributeKey: Any]? {
        #if os(iOS)
        return [.protectionKey: FileProtectionType.completeUnlessOpen]
        #else
        return nil
        #endif
    }
}

@MainActor
enum ShareRender {
    /// Points to pixels: 360 pt at 3× is the 1080 px a story is.
    static let scale: CGFloat = 3

    /// One frame of a card.
    static func cgImage(
        summary: ShareSummary,
        style: ShareStyle,
        units: UnitSystem,
        progress: Double = 1,
        photo: Image? = nil,
        character: ShareCharacter? = nil,
        flexSeconds: Double = .infinity
    ) -> CGImage? {
        let renderer = ImageRenderer(
            content: ShareCardView(
                summary: summary, style: style, units: units, progress: progress, photo: photo,
                character: character, flexSeconds: flexSeconds
            )
        )
        renderer.scale = scale
        // A sticker keeps its transparency; everything else is opaque.
        renderer.isOpaque = style != .sticker
        return renderer.cgImage
    }

    /// The finished card as an image for the share sheet.
    static func image(
        summary: ShareSummary, style: ShareStyle, units: UnitSystem, photo: Image? = nil,
        character: ShareCharacter? = nil
    ) -> Image? {
        guard let cgImage = cgImage(
            summary: summary, style: style, units: units, photo: photo, character: character
        ) else { return nil }
        return Image(cgImage, scale: scale, label: Text("\(summary.title), \(style.title) card"))
    }

    /// Put a sticker on the clipboard, transparency and all, to paste onto a story.
    /// As PNG data, so the see-through parts stay see-through wherever it is pasted.
    static func copy(_ image: CGImage) {
        #if canImport(UIKit)
        let sticker = UIImage(cgImage: image)
        if let png = sticker.pngData() {
            UIPasteboard.general.setData(png, forPasteboardType: UTType.png.identifier)
        } else {
            UIPasteboard.general.image = sticker
        }
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: .zero)])
        #endif
    }

    /// Frames a second for the character laid over a video. Fewer than the video's
    /// own, since every frame is a full picture held in memory until the export ends.
    static let flexFramesPerSecond = 20.0

    /// The character alone, on a transparent background, at each step of its flex:
    /// the frames of the animation laid over your own video.
    static func flexFrames(_ character: ShareCharacter) -> [CGImage] {
        let count = Int((FlexAnimation.duration * flexFramesPerSecond).rounded(.up)) + 1
        return (0..<count).compactMap { index in
            let renderer = ImageRenderer(
                content: CharacterFigure(
                    character: character.character,
                    level: character.level,
                    flex: FlexAnimation.flex(character.pose, after: Double(index) / flexFramesPerSecond)
                )
                .frame(width: 150, height: 210)
                .padding(10)
                .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 2)
                .environment(\.colorScheme, .dark)
            )
            renderer.scale = 2
            renderer.isOpaque = false
            return renderer.cgImage
        }
    }

    /// A picked photo, the right way up and no bigger than a story needs. Every frame
    /// of a video draws it, and a 48-megapixel original would make that crawl.
    static func downsampled(_ data: Data, maxPixels: Int = 2160) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Lets the cancel handler, which may run on any thread, reach the export session.
/// `cancelExport` is safe to call from anywhere; nothing else goes through this.
private final class ExportHandle: @unchecked Sendable {
    let session: AVAssetExportSession

    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}

@MainActor
enum StoryVideoMaker {
    /// The card's count-up as a 1080 × 1920 video: the numbers rise, then hold long
    /// enough to read. Frames after the count-up are identical, so the last one is
    /// drawn once and reused.
    static func animatedCard(
        to url: URL,
        holdsAfter: Double = ShareAnimation.countUpSeconds,
        frame: (_ progress: Double, _ seconds: Double) -> CGImage?,
        onProgress: (Double) -> Void
    ) async throws {
        let width = StoryVideo.pixelWidth
        let height = StoryVideo.pixelHeight
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
            ]
        )
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        guard writer.canAdd(input) else { throw ShareExportError.couldNotWrite }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ShareExportError.couldNotWrite }
        writer.startSession(atSourceTime: .zero)

        do {
            try await writeFrames(
                to: input, adaptor: adaptor, writer: writer, holdsAfter: holdsAfter,
                frame: frame, onProgress: onProgress
            )
        } catch {
            // Closed mid-way, or a frame failed: leave no half-written file behind.
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        input.markAsFinished()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            writer.finishWriting { @Sendable in done.resume() }
        }
        guard writer.status == .completed else {
            throw writer.error ?? ShareExportError.couldNotWrite
        }
    }

    private static func writeFrames(
        to input: AVAssetWriterInput,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        writer: AVAssetWriter,
        holdsAfter: Double,
        frame: (_ progress: Double, _ seconds: Double) -> CGImage?,
        onProgress: (Double) -> Void
    ) async throws {
        let width = StoryVideo.pixelWidth
        let height = StoryVideo.pixelHeight
        let count = StoryVideo.frameCount
        var settled: CGImage?
        for index in 0..<count {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            let progress = StoryVideo.progress(atFrame: index)
            let seconds = Double(index) / Double(StoryVideo.framesPerSecond)
            // Once everything has stopped moving, every frame is the same.
            let isHeld = progress >= 1 && seconds >= holdsAfter
            let image: CGImage
            if isHeld, let settled {
                image = settled
            } else {
                guard let drawn = frame(progress, seconds) else { throw ShareExportError.couldNotRender }
                image = drawn
                if isHeld { settled = drawn }
            }
            guard let buffer = pixelBuffer(from: image, width: width, height: height),
                  adaptor.append(
                      buffer,
                      withPresentationTime: CMTime(
                          value: CMTimeValue(index),
                          timescale: CMTimeScale(StoryVideo.framesPerSecond)
                      )
                  )
            else { throw writer.error ?? ShareExportError.couldNotWrite }
            onProgress(Double(index + 1) / Double(count))
            // Let the screen breathe between frames: drawing happens on the main actor.
            await Task.yield()
        }
    }

    /// Your video with the sticker laid over its lower part, fading in, and the
    /// character's flex above it when `character` has frames. Keeps the sound, and the
    /// first minute — a story does not take more.
    static func overlay(
        _ sticker: CGImage,
        character: [CGImage] = [],
        on source: URL,
        to output: URL
    ) async throws {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ShareExportError.noVideoInFile
        }
        let (naturalSize, transform) = try await videoTrack.load(.naturalSize, .preferredTransform)
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first

        let range = CMTimeRange(
            start: .zero,
            duration: CMTimeMinimum(duration, CMTime(seconds: 60, preferredTimescale: 600))
        )
        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw ShareExportError.couldNotWrite }
        try compositionVideo.insertTimeRange(range, of: videoTrack, at: .zero)
        if let audioTrack,
           let compositionAudio = composition.addMutableTrack(
               withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            try? compositionAudio.insertTimeRange(range, of: audioTrack, at: .zero)
        }

        // A phone video is stored sideways with a rotation to apply; the output is
        // the way up it was filmed. Some files carry the rotation without the shift
        // that brings the picture back into frame, so the shift is worked out here
        // rather than trusted.
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let renderSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let upright = transform.concatenating(
            CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY)
        )

        let videoLayer = CALayer()
        videoLayer.frame = CGRect(origin: .zero, size: renderSize)
        let stickerLayer = CALayer()
        // Most of the width on a portrait clip; on a landscape one, no more than
        // two-fifths of the height, so it stays in the lower part either way.
        let fit = min(
            renderSize.width * 0.82 / CGFloat(max(sticker.width, 1)),
            renderSize.height * 0.4 / CGFloat(max(sticker.height, 1))
        )
        let stickerWidth = CGFloat(sticker.width) * fit
        let stickerHeight = CGFloat(sticker.height) * fit
        // Core Animation's origin here is the bottom left, so this is near the bottom.
        stickerLayer.frame = CGRect(
            x: (renderSize.width - stickerWidth) / 2,
            y: renderSize.height * 0.07,
            width: stickerWidth,
            height: stickerHeight
        )
        stickerLayer.contents = sticker
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.beginTime = AVCoreAnimationBeginTimeAtZero
        fade.duration = 0.8
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        stickerLayer.add(fade, forKey: "fade")

        let parentLayer = CALayer()
        parentLayer.frame = CGRect(origin: .zero, size: renderSize)
        parentLayer.addSublayer(videoLayer)
        parentLayer.addSublayer(stickerLayer)
        if let first = character.first, let last = character.last {
            parentLayer.addSublayer(
                flexLayer(first: first, last: last, frames: character, above: stickerLayer.frame, in: renderSize)
            )
        }

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compositionVideo)
        layerInstruction.setTransform(upright, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = range
        instruction.layerInstructions = [layerInstruction]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = [instruction]
        // Standard dynamic range, so an HDR clip from the library does not come out
        // washed out once the numbers are drawn over it.
        videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer, in: parentLayer
        )

        guard let export = AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetHighestQuality
        ) else { throw ShareExportError.couldNotWrite }
        export.outputURL = output
        export.outputFileType = .mp4
        export.videoComposition = videoComposition
        // Closing the share screen stops the export rather than leaving it running.
        let handle = ExportHandle(export)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                export.exportAsynchronously { @Sendable in done.resume() }
            }
        } onCancel: {
            handle.session.cancelExport()
        }
        try Task.checkCancellation()
        guard export.status == .completed else {
            throw export.error ?? ShareExportError.couldNotWrite
        }
    }

    /// The character over the video, just above the sticker: plays its flex once
    /// from the start, then holds the last frame.
    private static func flexLayer(
        first: CGImage, last: CGImage, frames: [CGImage], above sticker: CGRect, in renderSize: CGSize
    ) -> CALayer {
        let aspect = CGFloat(first.width) / CGFloat(max(first.height, 1))
        // A third of the height on a portrait clip; on a landscape one, whatever is
        // left above the sticker.
        let room = renderSize.height - sticker.maxY - renderSize.height * 0.04
        let height = max(0, min(renderSize.height * 0.32, room, renderSize.width * 0.5 / aspect))
        let width = height * aspect
        let layer = CALayer()
        // The origin is the bottom left here too, so this sits just above the sticker.
        layer.frame = CGRect(
            x: (renderSize.width - width) / 2,
            y: sticker.maxY + renderSize.height * 0.02,
            width: width,
            height: height
        )
        layer.contentsGravity = .resizeAspect
        layer.contents = last
        let flex = CAKeyframeAnimation(keyPath: "contents")
        flex.values = frames
        flex.calculationMode = .discrete
        flex.beginTime = AVCoreAnimationBeginTimeAtZero
        flex.duration = Double(frames.count) / ShareRender.flexFramesPerSecond
        flex.fillMode = .both
        flex.isRemovedOnCompletion = false
        layer.add(flex, forKey: "flex")
        return layer
    }

    /// A frame the writer can take.
    private static func pixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB,
            attributes as CFDictionary, &buffer
        ) == kCVReturnSuccess, let pixelBuffer = buffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixelBuffer
    }
}
