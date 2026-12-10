//
//  RemoteImageView.swift
//  SilverScreen
//

import SwiftUI
import UIKit

/// Shared remote image. Inject `ImageLoader`; do not fetch in the view.
struct RemoteImageView: View {
    let path: String?
    let kind: ImageLoader.ImageKind
    let width: CGFloat
    let aspectRatio: CGFloat
    let imageLoader: ImageLoader
    var placeholderSystemImage: String = "photo"
    /// Continuous corner radius. Pass `0` when the image should run edge to edge.
    var cornerRadius: CGFloat = DesignRadius.media

    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    private var height: CGFloat { width / aspectRatio }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    DesignTheme.surface
                    Image(systemName: placeholderSystemImage)
                        .font(.title2)
                        .foregroundStyle(DesignTheme.textMuted)
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
        .reportsImageReadiness(expecting: path != nil, loaded: image != nil)
        .task(id: path) {
            await load()
        }
    }

    private func load() async {
        image = nil
        guard let path,
              let url = ImageLoader.imageURL(
                  path: path,
                  kind: kind,
                  targetWidthPoints: width,
                  scale: displayScale
              ) else {
            return
        }
        // `.task(id:)` cancels this load when the path changes; a cancelled or failed
        // load returns nil and must not overwrite what a newer load already showed.
        guard let loaded = await imageLoader.displayImage(
            for: url,
            targetSize: CGSize(width: width, height: height),
            scale: displayScale
        ) else {
            return
        }
        image = loaded
    }
}
