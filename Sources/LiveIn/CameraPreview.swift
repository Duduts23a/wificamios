import SwiftUI
import AVFoundation

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // layerClass di atas menjamin tipenya
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let portrait: Bool

    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        v.backgroundColor = .black
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ v: PreviewUIView, context: Context) {
        if v.previewLayer.session !== session { v.previewLayer.session = session }
        if let conn = v.previewLayer.connection {
            let angle: CGFloat = portrait ? 90 : 0
            if conn.isVideoRotationAngleSupported(angle) { conn.videoRotationAngle = angle }
        }
    }
}
