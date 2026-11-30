import SwiftUI
import UIKit

struct RemoteChatImageView: View {
    @Environment(AntigravityAPIClient.self) private var api
    let imageItem: TranscriptImage

    @State private var loadedImage: UIImage?
    @State private var loadError: String?
    @State private var isLoading = true
    @State private var showingLightbox = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let uiImage = loadedImage {
                    Button {
                        showingLightbox = true
                    } label: {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 260, maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                } else if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在加载图片...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 180, height: 110)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Button {
                        Task { await fetchImage() }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.title3)
                                .foregroundStyle(.orange)
                            Text(loadError ?? "图片加载失败，点击重试")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(12)
                        .frame(width: 200, height: 100)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let caption = imageItem.caption, !caption.isEmpty {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .task(id: imageItem.url) {
            await fetchImage()
        }
        .fullScreenCover(isPresented: $showingLightbox) {
            if let uiImage = loadedImage {
                ImageLightboxView(uiImage: uiImage, caption: imageItem.caption)
            }
        }
    }

    private func fetchImage() async {
        isLoading = true
        loadError = nil
        do {
            loadedImage = try await api.loadImage(from: imageItem.url)
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }
}

private struct ImageLightboxView: View {
    @Environment(\.dismiss) private var dismiss
    let uiImage: UIImage
    let caption: String?

    @State private var currentScale: CGFloat = 1.0
    @State private var steadyScale: CGFloat = 1.0
    @State private var currentOffset: CGSize = .zero
    @State private var steadyOffset: CGSize = .zero

    private var swiftUIImage: Image {
        Image(uiImage: uiImage)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                swiftUIImage
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(steadyScale * currentScale)
                    .offset(
                        x: steadyOffset.width + currentOffset.width,
                        y: steadyOffset.height + currentOffset.height
                    )
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                currentScale = value.magnification
                            }
                            .onEnded { value in
                                let next = steadyScale * value.magnification
                                withAnimation(.spring(response: 0.25)) {
                                    steadyScale = min(max(next, 1.0), 5.0)
                                    if steadyScale <= 1.02 {
                                        steadyScale = 1.0
                                        steadyOffset = .zero
                                    }
                                    currentScale = 1.0
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard steadyScale > 1.0 else { return }
                                currentOffset = value.translation
                            }
                            .onEnded { value in
                                guard steadyScale > 1.0 else { return }
                                steadyOffset = CGSize(
                                    width: steadyOffset.width + value.translation.width,
                                    height: steadyOffset.height + value.translation.height
                                )
                                currentOffset = .zero
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.25)) {
                            if steadyScale > 1.1 {
                                steadyScale = 1.0
                                steadyOffset = .zero
                            } else {
                                steadyScale = 2.5
                            }
                        }
                    }
            }
            .navigationTitle(caption ?? "图片预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(
                        item: swiftUIImage,
                        preview: SharePreview(caption ?? "Antigravity 图片", image: swiftUIImage)
                    ) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }
}
