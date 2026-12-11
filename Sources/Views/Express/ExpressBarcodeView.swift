import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

enum ExpressCodeImageBuilder {
    private static let context = CIContext()

    static func makeImage(content: String, type: ExpressCodeType, scale: CGFloat = 10) -> UIImage? {
        guard let data = content.data(using: .ascii) ?? content.data(using: .utf8) else { return nil }
        let ciImage: CIImage?
        switch type {
        case .barcode:
            let filter = CIFilter.code128BarcodeGenerator()
            filter.message = data
            filter.quietSpace = 10
            ciImage = filter.outputImage
        case .qr:
            let filter = CIFilter.qrCodeGenerator()
            filter.message = data
            filter.correctionLevel = "M"
            ciImage = filter.outputImage
        }
        guard let output = ciImage else { return nil }
        let transform = type == .barcode
            ? CGAffineTransform(scaleX: scale, y: scale * 2.4)
            : CGAffineTransform(scaleX: scale, y: scale)
        let scaled = output.transformed(by: transform)
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct ExpressCodeGraphicView: View {
    let content: String
    let type: ExpressCodeType
    var maxHeight: CGFloat = 110

    var body: some View {
        if let img = ExpressCodeImageBuilder.makeImage(content: content, type: type, scale: type == .qr ? 12 : 6) {
            Image(uiImage: img)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
                .padding(type == .qr ? 12 : 8)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            Text("码图生成失败")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(height: maxHeight)
        }
    }
}

/// Full-screen scanner-optimized overlay: sets screen brightness to 100%, rotates CODE128 90° to span screen height.
struct ExpressFullscreenCodeView: View {
    let code: ExpressIdentityCode
    @Environment(\.dismiss) private var dismiss
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.white.ignoresSafeArea()

                if code.type == .barcode {
                    VStack(spacing: 14) {
                        Text("\(code.platform.fullLabel) · 身份码")
                            .font(.headline)
                            .foregroundStyle(.black.opacity(0.65))
                        if let img = ExpressCodeImageBuilder.makeImage(content: code.content, type: .barcode, scale: 8) {
                            Image(uiImage: img)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: geo.size.height - 96, maxHeight: geo.size.width * 0.56)
                        }
                        Text(code.content)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .tracking(2)
                            .foregroundStyle(.black)
                        Text("轻点屏幕任意位置退出全屏亮码")
                            .font(.caption2)
                            .foregroundStyle(.black.opacity(0.45))
                    }
                    .frame(width: geo.size.height, height: geo.size.width)
                    .rotationEffect(.degrees(90))
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                } else {
                    VStack(spacing: 18) {
                        Text("\(code.platform.fullLabel) · 身份码")
                            .font(.headline)
                            .foregroundStyle(.black.opacity(0.7))
                        if let img = ExpressCodeImageBuilder.makeImage(content: code.content, type: .qr, scale: 14) {
                            Image(uiImage: img)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: min(geo.size.width - 64, 300), height: min(geo.size.width - 64, 300))
                        }
                        Text(code.content)
                            .font(.system(size: 18, weight: .bold, design: .monospaced))
                            .tracking(2)
                            .foregroundStyle(.black)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Text("轻点屏幕任意位置退出全屏亮码")
                            .font(.caption)
                            .foregroundStyle(.black.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { dismiss() }
        }
        .statusBarHidden(true)
        .onAppear {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1.0
        }
        .onDisappear {
            UIScreen.main.brightness = savedBrightness
        }
    }
}

/// Shows all logged-in platforms' identity codes simultaneously on one screen at max brightness.
struct ExpressAllCodesSheet: View {
    let codes: [ExpressIdentityCode]
    @Environment(\.dismiss) private var dismiss
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                ForEach(codes) { item in
                    VStack(spacing: 6) {
                        HStack {
                            Circle()
                                .fill(item.platform.brandColor)
                                .frame(width: 8, height: 8)
                            Text(item.platform.label)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                            Spacer()
                            Text(item.content)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.black.opacity(0.75))
                                .lineLimit(1)
                        }
                        ExpressCodeGraphicView(
                            content: item.content,
                            type: item.type,
                            maxHeight: item.type == .qr ? 120 : 72
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text("轻点屏幕退出全部平台码")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.top, 2)
            }
            .padding(14)
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .statusBarHidden(true)
        .onAppear {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1.0
        }
        .onDisappear {
            UIScreen.main.brightness = savedBrightness
        }
    }
}
