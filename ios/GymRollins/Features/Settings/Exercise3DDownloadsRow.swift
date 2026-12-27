import SwiftUI

/// How much space the downloaded 3D exercises take, and removing them on a tap. Shown only when the app has 3D.
struct Exercise3DDownloadsRow: View {
    @Environment(AppEnvironment.self) private var env
    let source: any Exercise3DSource
    /// Nil until it has been counted.
    @State private var usedBytes: Int?
    @State private var confirming = false
    @State private var working = false
    @State private var failed = false

    static func sizeText(_ bytes: Int) -> String {
        bytes == 0 ? "None" : bytes.formatted(.byteCount(style: .file))
    }

    var body: some View {
        Button { confirming = true; failed = false } label: {
            HStack {
                Text("3D exercise downloads").foregroundStyle(Theme.textPrimary)
                Spacer()
                if let usedBytes { Text(Self.sizeText(usedBytes)).foregroundStyle(Theme.textSecondary) }
            }
        }
        .disabled(working || (usedBytes ?? 0) == 0)
        .accessibilityIdentifier("settings.3dDownloads")
        .task { usedBytes = await source.usedBytes() }
        .confirmationDialog("They download again when you open an exercise.", isPresented: $confirming,
                            titleVisibility: .visible) {
            Button("Remove downloads", role: .destructive, action: remove)
                .accessibilityIdentifier("settings.3dDownloads.remove")
        }
        if failed {
            Text("Couldn't remove all downloads. Please try again.").font(.footnote)
                .foregroundStyle(Theme.destructive)
                .accessibilityIdentifier("settings.3dDownloads.error")
        }
    }

    private func remove() {
        working = true
        Task {
            do { try await env.remove3DDownloads() } catch {
                AppEnvironment.log.error("Remove 3D downloads failed: \(error.localizedDescription, privacy: .public)")
                failed = true
            }
            usedBytes = await source.usedBytes()
            working = false
        }
    }
}
