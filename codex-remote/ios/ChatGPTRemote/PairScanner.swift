import AVFoundation
import SwiftUI
import UIKit

/// Only fill the form. Never send a request or follow arbitrary links on scan.
struct PairScanner: View {
    let onRead: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var failed = false
    @State private var selected = false
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var cameraError = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if camera == .authorized && !cameraError {
                        QRPreview(onValue: read, unavailable: { cameraError = true })
                            .frame(maxWidth: 440).aspectRatio(1, contentMode: .fit)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 26))
                            .overlay(Image(systemName: "viewfinder").font(.system(size: 94, weight: .ultraLight)).foregroundColor(.white.opacity(0.85)))
                            .accessibilityLabel("扫描电脑窗口中的二维码")
                    } else {
                        Image(systemName: "qrcode.viewfinder").font(.system(size: 70)).foregroundStyle(.teal).padding()
                        if camera == .notDetermined {
                            Button("打开相机") {
                                AVCaptureDevice.requestAccess(for: .video) { ok in
                                    DispatchQueue.main.async { camera = ok ? .authorized : .denied }
                                }
                            }.buttonStyle(.borderedProminent)
                        } else {
                            Text("相机不可用。请粘贴配对链接，或在系统设置中允许相机访问。")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("请核对电脑地址。扫码只填入配对信息，不会自动连接。").font(.subheadline)
                    SecureField("粘贴电脑上的 HTTPS 配对链接", text: $link)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    if failed { Text("链接无效，请使用电脑窗口中的配对二维码或链接。").foregroundStyle(.red) }
                    Button("填入配对信息") { read(link) }.buttonStyle(.borderedProminent).disabled(link.isEmpty)
                }.padding(22)
            }
            .navigationTitle("扫码配对").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }

    private func read(_ raw: String) {
        guard !selected else { return }
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "#pair=")
        guard parts.count == 2, let origin = GatewayOrigin(rootInput: parts[0]),
              parts[1].range(of: #"^[0-9A-F]{4}(-[0-9A-F]{4}){3}$"#, options: .regularExpression) != nil else {
            failed = true; return
        }
        selected = true; link = ""; onRead(origin.canonical, parts[1]); dismiss()
    }
}

private struct QRPreview: UIViewRepresentable {
    let onValue: (String) -> Void
    let unavailable: () -> Void
    func makeUIView(context: Context) -> CameraView {
        let view = CameraView()
        view.onValue = onValue
        if !view.configure() { DispatchQueue.main.async { unavailable() } }
        return view
    }
    func updateUIView(_ view: CameraView, context: Context) { view.onValue = onValue }
    static func dismantleUIView(_ view: CameraView, coordinator: ()) { view.stop() }
}

private final class CameraView: UIView, AVCaptureMetadataOutputObjectsDelegate {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var onValue: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let worker = DispatchQueue(label: "app.chatgptremote.qr")
    func configure() -> Bool {
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return false }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let preview = layer as! AVCaptureVideoPreviewLayer
        preview.videoGravity = .resizeAspectFill; preview.session = session
        worker.async { [session] in session.startRunning() }
        return true
    }
    func stop() { onValue = nil; worker.async { [session] in session.stopRunning() } }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        if let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue { onValue?(code) }
    }
}
