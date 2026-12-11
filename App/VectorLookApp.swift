import SwiftUI

/// The host app only exists to carry the two Quick Look extensions.
/// Launch it once after installing so macOS registers them.
@main
struct VectorLookApp: App {
    var body: some Scene {
        WindowGroup("VectorLook") {
            VStack(alignment: .leading, spacing: 14) {
                Text("VectorLook").font(.largeTitle.bold())
                Text("Quick Look previews and Finder thumbnails for DXF and CorelDRAW (.cdr) files.")
                    .font(.title3)
                Divider()
                Label("Select a .dxf or .cdr file in Finder and press Space.", systemImage: "space")
                Label("Finder icons switch to thumbnails of the drawing.", systemImage: "photo.on.rectangle")
                Label("CDR previews use the thumbnail CorelDRAW saves inside the file.", systemImage: "info.circle")
                Divider()
                Text("Nothing showing? Open System Settings → General → Login Items & Extensions → Quick Look and turn on both VectorLook items. Then run `qlmanage -r` in Terminal.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("You can close this window; the extensions keep working.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(width: 520)
        }
        .windowResizability(.contentSize)
    }
}
