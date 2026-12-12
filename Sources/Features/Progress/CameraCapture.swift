import SwiftUI
import UIKit

/// The camera, for taking a progress photograph on the spot.
///
/// A progress photo is usually taken deliberately, in the same spot and the
/// same light each week, and making somebody leave for the camera app and
/// come back with a trip through their library in between is three steps
/// where there should be one.
///
/// `UIImagePickerController` rather than anything newer because this needs
/// exactly what it does and nothing else: open the camera, take one picture,
/// hand it back. `allowsEditing` stays off — a progress photo that has been
/// cropped differently each week is no longer a comparison.
struct CameraCapture: UIViewControllerRepresentable {
    /// Called with the picture, on the main actor. Not called at all if the
    /// user backs out.
    let onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    /// False on a simulator, and on anything without a working camera.
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.allowsEditing = false
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onFinish: { dismiss() })
    }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate,
                             UINavigationControllerDelegate {
        private let onCapture: (UIImage) -> Void
        private let onFinish: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onFinish: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onFinish = onFinish
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            onFinish()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish()
        }
    }
}
