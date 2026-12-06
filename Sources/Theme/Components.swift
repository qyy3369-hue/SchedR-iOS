import SwiftUI
import UIKit
import AVFoundation
import AudioToolbox
import WebKit

// MARK: - Haptic Feedback

enum HapticFeedback {
    static func light() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.prepare()
        gen.impactOccurred()
    }

    static func medium() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.prepare()
        gen.impactOccurred()
    }

    static func selection() {
        let gen = UISelectionFeedbackGenerator()
        gen.prepare()
        gen.selectionChanged()
    }

    static func success() {
        let gen = UINotificationFeedbackGenerator()
        gen.prepare()
        gen.notificationOccurred(.success)
    }
}

// MARK: - Tactile Apple Music Button Style

struct ScalePressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.76), value: configuration.isPressed)
    }
}

// MARK: - Apple Music Reusable Components

struct AppleMusicHeroCard<Content: View>: View {
    let colors: [Color]
    var cornerRadius: CGFloat = 22
    var padding: CGFloat = 18
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Subtle ambient radial sheen inspired by Apple Music artwork cards
            RadialGradient(
                colors: [Color.white.opacity(0.24), Color.clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 210
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .allowsHitTesting(false)

            content()
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.32), Color.white.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
        )
        .shadow(color: (colors.first ?? CDSColors.brand).opacity(0.28), radius: 16, y: 8)
    }
}

struct GlassPillButton: View {
    let title: String
    var systemImage: String? = nil
    var prominent: Bool = false
    var action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            HapticFeedback.light()
            action()
        } label: {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(prominent ? Color.white : CDSColors.inkPrimary(scheme))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background {
                if prominent {
                    Capsule().fill(CDSColors.brandGradient)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay(
                Capsule().stroke(
                    prominent ? Color.white.opacity(0.22) : CDSColors.hairline(scheme),
                    lineWidth: 0.5
                )
            )
        }
        .buttonStyle(ScalePressButtonStyle())
    }
}

struct CourseArtworkTile: View {
    let name: String
    var size: CGFloat = 42
    var cornerRadius: CGFloat = 11
    var icon: String = "book.closed.fill"
    var muted: Bool = false

    var body: some View {
        let colors = muted
            ? [Color.secondary.opacity(0.35), Color.secondary.opacity(0.22)]
            : CDSColors.courseArtworkColors(for: name)

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Color.white.opacity(muted ? 0.75 : 0.95))
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.22), lineWidth: 0.5)
        )
        .shadow(color: (colors.first ?? .clear).opacity(muted ? 0 : 0.25), radius: 5, y: 2)
    }
}

struct AppleMusicSegmentBar: View {
    let titles: [String]
    @Binding var selection: Int
    var reduceMotion: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Namespace private var ns

    private var selectedPillGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.784, green: 0.063, blue: 0.180), // #C8102E (>5.9:1 vs white)
                Color(red: 0.722, green: 0.059, blue: 0.165)  // #B80F2A (>6.6:1 vs white)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(titles.enumerated()), id: \.offset) { idx, title in
                let isSelected = (selection == idx)
                Button {
                    HapticFeedback.selection()
                    if reduceMotion {
                        selection = idx
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            selection = idx
                        }
                    }
                } label: {
                    Text(title)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.white : CDSColors.inkSecondary(scheme))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 6)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(selectedPillGradient)
                                    .matchedGeometryEffect(id: "am_seg_pill", in: ns)
                                    .shadow(color: Color(red: 0.722, green: 0.059, blue: 0.165).opacity(0.28), radius: 5, y: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(CDSColors.elevatedSurface(scheme), in: Capsule())
        .overlay(Capsule().stroke(CDSColors.hairline(scheme), lineWidth: 0.5))
    }
}

struct PillBadge: View {
    let text: String
    var color: Color = CDSColors.brand

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 3.5)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct EmptyStateCard: View {
    let icon: String
    let title: String
    let subtitle: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(CDSColors.brandSoft(scheme))
                    .frame(width: 56, height: 56)
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(CDSColors.brandForeground(scheme))
            }
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(CDSColors.inkPrimary(scheme))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(CDSColors.inkSecondary(scheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
            if let actionTitle, let action {
                Button {
                    HapticFeedback.light()
                    action()
                } label: {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(CDSColors.brandGradient, in: Capsule())
                }
                .buttonStyle(ScalePressButtonStyle())
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .cdsCard()
    }
}

// MARK: - Native AVFoundation QR Scanner Sheet

struct QRScannerSheet: View {
    let title: String
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var manualInput = ""
    @State private var showManual = false

    var body: some View {
        NavigationStack {
            ZStack {
                QRScannerRepresentable { code in
                    onCode(code)
                    dismiss()
                }
                .ignoresSafeArea()

                VStack {
                    Spacer()
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [.white.opacity(0.92), CDSColors.brandAccent.opacity(0.9)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 2.5
                        )
                        .frame(width: 242, height: 242)
                    Text("将设备或座位二维码置于框内自动识别")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.58), in: Capsule())
                        .padding(.top, 18)
                    Spacer()
                    Button("无法扫码？手动粘贴二维码内容") {
                        HapticFeedback.light()
                        showManual = true
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("手动输入二维码内容", isPresented: $showManual) {
                TextField("粘贴二维码链接或编码", text: $manualInput)
                Button("取消", role: .cancel) {}
                Button("确定") {
                    let trimmed = manualInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        onCode(trimmed)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct QRScannerRepresentable: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onFound = onFound
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onFound: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmit = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            showFallbackLabel("当前设备不支持相机扫码，请点击下方手动输入")
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr, .code128, .ean13]
        }

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        self.previewLayer = preview

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.session.startRunning()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.stopRunning()
            }
        }
    }

    private func showFallbackLabel(_ text: String) {
        let label = UILabel()
        label.text = text
        label.textColor = .white
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !didEmit,
              let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let code = obj.stringValue, !code.isEmpty else { return }
        didEmit = true
        session.stopRunning()
        AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
        onFound?(code)
    }
}

// MARK: - Authenticated WKWebView Sheet (Chaoxing Seat Sign-in & Dorm Power Recharge)

struct CookieWebViewSheet: View {
    let title: String
    let url: URL
    var cookies: [HTTPCookie] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CookieWebViewRepresentable(url: url, cookies: cookies)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            UIApplication.shared.open(url)
                        } label: {
                            Image(systemName: "safari")
                        }
                    }
                }
        }
    }
}

private struct CookieWebViewRepresentable: UIViewRepresentable {
    let url: URL
    let cookies: [HTTPCookie]

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: cfg)
        let store = cfg.websiteDataStore.httpCookieStore
        let group = DispatchGroup()
        for c in cookies {
            group.enter()
            store.setCookie(c) { group.leave() }
        }
        group.notify(queue: .main) {
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct WebURLItem: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
    let cookies: [HTTPCookie]
}

// MARK: - Shared Native NavigationStack Destinations

extension View {
    func withAppRouteDestinations() -> some View {
        self.navigationDestination(for: AppRoute.self) { route in
            Group {
                switch route {
                case .power:
                    PowerView()
                case .seat:
                    SeatView()
                case .friends(let fid):
                    FriendsView(initialFriendId: fid)
                case .chaoxing:
                    ChaoxingHubView()
                case .homework:
                    HomeworkListScreen()
                }
            }
            .toolbar(.hidden, for: .tabBar)
        }
    }
}
