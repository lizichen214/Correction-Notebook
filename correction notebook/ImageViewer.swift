import SwiftUI
import AppKit

/// 点击缩略图后弹出的全屏大图查看器：双击/捏合缩放 + 拖拽平移。
struct ImageViewerView: View {
    let image: NSImage
    @Environment(\.dismiss) private var dismiss

    @State private var scale: CGFloat = 1.0
    @State private var steadyScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var steadyOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .gesture(magnify)
                .simultaneousGesture(drag)
                .onTapGesture(count: 2) { toggleZoom() }

            VStack {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("关闭（Esc）")
                }
                Spacer()
                Text("拖拽移动 · 双击/捏合缩放")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
            .padding(12)
        }
        .frame(minWidth: 720, minHeight: 560)
    }

    // 捏合缩放：以手势开始时的 scale 为基准累积，避免松手后跳回
    private var magnify: some Gesture {
        MagnificationGesture()
            .onChanged { v in
                scale = min(max(v * steadyScale, 0.5), 8.0)
            }
            .onEnded { _ in
                steadyScale = scale
                if scale <= 1.0 {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        resetView()
                    }
                }
            }
    }

    // 拖拽平移：放大后（scale > 1）用触控板/鼠标拖动看细节
    private var drag: some Gesture {
        DragGesture()
            .onChanged { v in
                guard scale > 1.0 else { return }
                offset = CGSize(
                    width: steadyOffset.width + v.translation.width,
                    height: steadyOffset.height + v.translation.height
                )
            }
            .onEnded { _ in
                steadyOffset = offset
            }
    }

    private func toggleZoom() {
        withAnimation(.easeInOut(duration: 0.15)) {
            if scale > 1.5 {
                resetView()
            } else {
                scale = 2.5
                steadyScale = 2.5
            }
        }
    }

    private func resetView() {
        scale = 1.0
        steadyScale = 1.0
        offset = .zero
        steadyOffset = .zero
    }
}

/// 可点击放大的图片：显示缩略图，点击弹出大图。
/// - `size` 非空：固定尺寸缩略图（配合 `.fill` 裁剪填充），命中区域精确等于裁剪框，避免长图放大溢出后误触。
/// - `size` 为空：按内容自适应（`.fit`），命中区域为图像实际范围。
struct ZoomableImage: View {
    let image: NSImage
    var contentMode: ContentMode = .fit
    var size: CGSize? = nil
    var cornerRadius: CGFloat = 8
    @State private var showingFull = false

    var body: some View {
        Group {
            if let s = size {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .frame(width: s.width, height: s.height)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                    .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
            } else {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .contentShape(Rectangle())
            }
        }
        .onTapGesture { showingFull = true }
        .sheet(isPresented: $showingFull) {
            ImageViewerView(image: image)
        }
    }
}
