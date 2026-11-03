@preconcurrency import AVFoundation
import BodVodCore
import CoreVideo
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// The character share, moving: the character flexes its whole body and relaxes again,
// so it loops without a jump. One pass over the frames makes both files: a story video
// for Instagram, and a smaller GIF for chats like WhatsApp. Both go to the share
// folder, like every other share.

enum CharacterMotion {
    /// How long the held squeeze lasts before relaxing.
    static let hold = 0.8
    /// How long relaxing back to rest takes.
    static let fall = 0.6
    /// At rest at the end, which runs into the pause at the start of the next loop.
    static let rest = 0.25

    static var seconds: Double { FlexAnimation.duration + hold + fall + rest }

    static let framesPerSecond = 30
    static var frameCount: Int { Int((seconds * Double(framesPerSecond)).rounded()) }

    /// Every other frame goes into the GIF, at 15 a second.
    static let gifStride = 2
    /// The GIF is half the video's size, 540 × 960: chats show it small, and at full
    /// size it would be several times more to send.
    static let gifScale = 0.5

    /// The flex `elapsed` seconds in: the same rise and squeezes as after a workout,
    /// then a hold, then back to rest.
    static func flex(after elapsed: Double) -> CharacterFlex {
        let settled = FlexAnimation.duration
        var flex = FlexAnimation.flex(.wholeBody, after: min(elapsed, settled))
        let relaxed = min(max((elapsed - settled - hold) / fall, 0), 1)
        flex.amount *= 1 - relaxed
        return flex
    }
}

@MainActor
enum CharacterMotionMaker {
    struct Files {
        let gif: URL
        let video: URL
    }

    /// Draws every frame with `frame`, which gives a 1080 × 1920 image of the card.
    static func make(
        frame: (CharacterFlex) -> CGImage?,
        onProgress: (Double) -> Void
    ) async throws -> Files {
        let width = StoryVideo.pixelWidth
        let height = StoryVideo.pixelHeight
        let videoURL = ShareFiles.temporaryURL(named: "BodVod-character.mp4")
        let gifURL = ShareFiles.temporaryURL(named: "BodVod-character.gif")

        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mp4)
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
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ]
        )
        guard writer.canAdd(input) else { throw ShareExportError.couldNotWrite }
        writer.add(input)

        let count = CharacterMotion.frameCount
        let gifCount = (count + CharacterMotion.gifStride - 1) / CharacterMotion.gifStride
        guard let gif = CGImageDestinationCreateWithURL(
            gifURL as CFURL, UTType.gif.identifier as CFString, gifCount, nil
        ) else { throw ShareExportError.couldNotWrite }
        let loops: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ]
        CGImageDestinationSetProperties(gif, loops as CFDictionary)
        let delay = Double(CharacterMotion.gifStride) / Double(CharacterMotion.framesPerSecond)
        let timing: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay,
            ],
        ]

        guard writer.startWriting() else { throw writer.error ?? ShareExportError.couldNotWrite }
        writer.startSession(atSourceTime: .zero)

        do {
            for index in 0..<count {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                let seconds = Double(index) / Double(CharacterMotion.framesPerSecond)
                guard let image = frame(CharacterMotion.flex(after: seconds)) else {
                    throw ShareExportError.couldNotRender
                }
                guard let buffer = pixelBuffer(from: image, pool: adaptor.pixelBufferPool, width: width, height: height),
                      adaptor.append(
                          buffer,
                          withPresentationTime: CMTime(
                              value: CMTimeValue(index),
                              timescale: CMTimeScale(CharacterMotion.framesPerSecond)
                          )
                      )
                else { throw writer.error ?? ShareExportError.couldNotWrite }
                if index.isMultiple(of: CharacterMotion.gifStride) {
                    guard let small = scaled(image, by: CharacterMotion.gifScale) else {
                        throw ShareExportError.couldNotRender
                    }
                    CGImageDestinationAddImage(gif, small, timing as CFDictionary)
                }
                onProgress(Double(index + 1) / Double(count))
                // Drawing happens on the main actor, so let the screen breathe.
                await Task.yield()
            }
        } catch {
            // Closed mid-way, or a frame failed: leave no half-written files behind.
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: videoURL)
            try? FileManager.default.removeItem(at: gifURL)
            throw error
        }

        input.markAsFinished()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            writer.finishWriting { @Sendable in done.resume() }
        }
        guard writer.status == .completed, CGImageDestinationFinalize(gif) else {
            try? FileManager.default.removeItem(at: videoURL)
            try? FileManager.default.removeItem(at: gifURL)
            throw writer.error ?? ShareExportError.couldNotWrite
        }
        return Files(gif: gifURL, video: videoURL)
    }

    /// A frame the writer can take, from its own pool when it has one.
    private static func pixelBuffer(
        from image: CGImage, pool: CVPixelBufferPool?, width: Int, height: Int
    ) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        } else {
            let attributes: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ]
            CVPixelBufferCreate(
                kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB,
                attributes as CFDictionary, &buffer
            )
        }
        guard let pixelBuffer = buffer else { return nil }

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

    private static func scaled(_ image: CGImage, by factor: Double) -> CGImage? {
        let width = Int((Double(image.width) * factor).rounded())
        let height = Int((Double(image.height) * factor).rounded())
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
