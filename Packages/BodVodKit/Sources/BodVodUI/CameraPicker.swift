#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The camera, for a photo or a short video to share a workout over.
///
/// The system camera screen rather than a custom one: it already does focus,
/// exposure, flash, and switching lenses well, and it asks for camera and microphone
/// permission itself the first time.
struct CameraPicker: UIViewControllerRepresentable {
    enum Mode: Hashable, Identifiable {
        case photo, video
        var id: Self { self }
    }

    let mode: Mode
    let onPhoto: (UIImage) -> Void
    let onVideo: (URL) -> Void
    /// Called when the camera is finished with, taken or cancelled: close it here.
    let onDone: () -> Void

    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        switch mode {
        case .photo:
            picker.mediaTypes = [UTType.image.identifier]
            picker.cameraCaptureMode = .photo
        case .video:
            picker.mediaTypes = [UTType.movie.identifier]
            picker.cameraCaptureMode = .video
            // A story takes a minute at most.
            picker.videoMaximumDuration = 60
            picker.videoQuality = .typeHigh
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: CameraPicker

        init(_ parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onPhoto(image)
            } else if let recorded = info[.mediaURL] as? URL {
                // The camera's file goes when the picker does, so keep a copy.
                let copy = ShareFiles.temporaryURL(named: "BodVod-recording.\(recorded.pathExtension)")
                if (try? FileManager.default.copyItem(at: recorded, to: copy)) != nil {
                    parent.onVideo(copy)
                }
            }
            parent.onDone()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onDone()
        }
    }
}
#endif
