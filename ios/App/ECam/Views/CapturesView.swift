import SwiftUI

/// Lists encrypted captures (as a count and size, never as images) and offers
/// export and deletion.
struct CapturesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var exporting: [URL]?
    @State private var offerDeleteAfterExport: [URL]?
    @State private var confirmDeleteAll = false

    var body: some View {
        let urls = model.captureURLs()
        NavigationStack {
            List {
                Section {
                    LabeledContent("Encrypted photos", value: "\(urls.count)")
                    LabeledContent(
                        "Total size",
                        value: ByteCountFormatter.string(fromByteCount: model.captureStore.totalSize(of: urls), countStyle: .file)
                    )
                } footer: {
                    Text("These files can only be decrypted on your computer. You can also find them in the Files app under On My iPhone › ECam.")
                }

                Section {
                    Button("Export all…") { exporting = urls }
                        .disabled(urls.isEmpty)
                    Button("Delete all…", role: .destructive) { confirmDeleteAll = true }
                        .disabled(urls.isEmpty)
                }
            }
            .navigationTitle("Captures")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: Binding(get: { exporting.map(ExportItems.init) }, set: { exporting = $0?.urls })) { items in
                ActivityView(items: items.urls) { completed in
                    exporting = nil
                    if completed { offerDeleteAfterExport = items.urls }
                }
                .ignoresSafeArea()
            }
            .confirmationDialog(
                "Delete the exported photos from this phone?",
                isPresented: Binding(get: { offerDeleteAfterExport != nil }, set: { if !$0 { offerDeleteAfterExport = nil } }),
                titleVisibility: .visible,
                presenting: offerDeleteAfterExport
            ) { exported in
                Button("Delete \(exported.count) from this phone", role: .destructive) {
                    model.deleteCaptures(exported)
                }
                Button("Keep", role: .cancel) {}
            } message: { _ in
                Text("Only delete them once you've confirmed they arrived safely.")
            }
            .confirmationDialog(
                "Delete all encrypted photos?",
                isPresented: $confirmDeleteAll,
                titleVisibility: .visible
            ) {
                Button("Delete \(urls.count) photos", role: .destructive) {
                    model.deleteCaptures(urls)
                }
            } message: {
                Text("Photos that haven't been copied to your computer will be lost.")
            }
        }
    }
}

private struct ExportItems: Identifiable {
    let urls: [URL]
    var id: [URL] { urls }
}

/// UIActivityViewController wrapper; used instead of ShareLink so we know
/// whether the export completed, to offer deletion afterwards.
struct ActivityView: UIViewControllerRepresentable {
    let items: [URL]
    let onComplete: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.excludedActivityTypes = [.assignToContact, .addToReadingList, .print, .saveToCameraRoll]
        vc.completionWithItemsHandler = { _, completed, _, _ in onComplete(completed) }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
