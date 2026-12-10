// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import LeanDesignSystem
import LeanDomain

/// The "Report a problem" window. It is a real window rather than part of the popover, because the popover closes
/// as soon as a file picker or another app takes focus.
@MainActor
public final class ReportProblemWindow: NSObject, NSWindowDelegate {
    public static let shared = ReportProblemWindow()
    private var window: NSWindow?

    public func show() {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: ReportProblemView.idealWidth, height: 520),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = tr("Report a problem")
        window.isReleasedWhenClosed = false
        window.delegate = self
        let host = NSHostingView(rootView: ReportProblemView(reporter: .shared) { [weak self] in
            self?.window?.close()
        }.jTextSizeRoot())
        window.contentView = host
        window.setContentSize(host.fittingSize)   // open at the form's natural size
        self.window = window
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) { window = nil }
}

struct ReportProblemView: View {
    @ObservedObject var reporter: ErrorReporter
    let close: () -> Void

    @State private var title = ""
    @State private var description = ""
    @State private var images: [AttachedImage] = []
    @State private var state: SendState = .editing
    @State private var imageError: String?
    @State private var isDropTargeted = false

    enum SendState: Equatable { case editing, sending, done(ErrorReporter.SubmitResult) }

    struct AttachedImage: Identifiable, Equatable {
        let id = UUID()
        let image: ReportImage
        let preview: NSImage
    }

    static let minWidth: CGFloat = 460
    static let idealWidth: CGFloat = 520

    private var canSend: Bool {
        description.trimmingCharacters(in: .whitespacesAndNewlines).count >= 10 && state == .editing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .done(let result) = state {
                resultView(result)
            } else {
                form
            }
        }
        .padding(18)
        // A minimum and ideal width keep wrapped text from being measured at a sliver of width,
        // which made the window taller than the screen.
        .frame(minWidth: Self.minWidth, idealWidth: Self.idealWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Summary")).jFont(12, weight: .medium).foregroundStyle(.secondary)
            TextField(tr("Optional, e.g. Brightness keys stop working after sleep"), text: $title)
                .textFieldStyle(.roundedBorder)

            Text(tr("What happened?")).jFont(12, weight: .medium).foregroundStyle(.secondary)
            TextEditor(text: $description)
                .font(.system(size: 13))
                .frame(minHeight: 120, idealHeight: 160, maxHeight: 260)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            Text(tr("Describe what you did, what you expected and what happened instead (at least 10 characters)."))
                .jFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(tr("Screenshots")).jFont(12, weight: .medium).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Add images…")) { pickImages() }
                    .disabled(images.count >= ReportConfig.maxImages)
            }
            imageStrip
            if let imageError { Text(imageError).jFont(11).foregroundStyle(.orange) }

            Text(tr("The report includes the LeanMac log, the app and macOS versions and the Mac model. Your name, home folder, computer name and network addresses are removed first."))
                .jFont(11).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(tr("View log")) { openLogPreview() }
                Spacer()
                Button(tr("Cancel")) { close() }.keyboardShortcut(.cancelAction)
                Button {
                    send()
                } label: {
                    if state == .sending { ProgressView().controlSize(.small) } else { Text(tr("Send report")) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSend)
            }
        }
    }

    private var imageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(images) { item in
                    ZStack(alignment: .topTrailing) {
                        Image(nsImage: item.preview).resizable().scaledToFill()
                            .frame(width: 96, height: 64).clipShape(RoundedRectangle(cornerRadius: 6))
                        Button { images.removeAll { $0.id == item.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .buttonStyle(.plain).padding(3)
                        .accessibilityLabel(tr("Remove image"))
                    }
                }
                if images.isEmpty {
                    Text(tr("Drop or paste images here"))
                        .jFont(11).foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 64)
                }
            }
        }
        .frame(height: 70)
        .background(RoundedRectangle(cornerRadius: 8)
            .stroke(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4])))
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers); return true
        }
        .onPasteCommand(of: [.png, .jpeg, .tiff, .fileURL]) { providers in handleDrop(providers) }
    }

    @ViewBuilder private func resultView(_ result: ErrorReporter.SubmitResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch result {
            case .sent(let id):
                Label(tr("Report sent. Thank you!"), systemImage: "checkmark.circle.fill").jFont(15, weight: .semibold)
                if !id.isEmpty {
                    Text(tr("Reference: \(id)")).jFont(12, design: .monospaced).textSelection(.enabled)
                }
            case .queued:
                Label(tr("Report saved"), systemImage: "tray.and.arrow.up.fill").jFont(15, weight: .semibold)
                Text(tr("The report server could not be reached. LeanMac sends the report automatically later."))
                    .jFont(12).fixedSize(horizontal: false, vertical: true)
            case .failed:
                Label(tr("The report could not be sent"), systemImage: "exclamationmark.triangle.fill").jFont(15, weight: .semibold)
                Text(tr("Please try again later."))
                    .jFont(12).fixedSize(horizontal: false, vertical: true)
            }
            HStack { Spacer(); Button(tr("Close")) { close() }.keyboardShortcut(.defaultAction) }
        }
    }

    // MARK: - Actions

    private func send() {
        state = .sending
        let title = self.title, description = self.description, attached = images.map(\.image)
        Task { @MainActor in
            let result = await reporter.submitUserReport(title: title, description: description, images: attached)
            state = .done(result)
        }
    }

    private func pickImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(addImage(at:))
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in addImage(at: url) }
                }
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage, let tiff = image.tiffRepresentation else { return }
                    Task { @MainActor in addImage(data: tiff) }
                }
            }
        }
    }

    private func addImage(at url: URL) {
        guard let data = try? Data(contentsOf: url) else { imageError = tr("This file could not be read."); return }
        addImage(data: data)
    }

    private func addImage(data: Data) {
        guard images.count < ReportConfig.maxImages else { return }
        guard let prepared = ReportImageScaler.prepare(data), let image = ReportImage(data: prepared),
              let preview = NSImage(data: prepared) else {
            imageError = tr("Only PNG, JPEG, HEIC or TIFF images can be attached.")
            return
        }
        imageError = nil
        images.append(AttachedImage(image: image, preview: preview))
    }

    private func openLogPreview() {
        Task { @MainActor in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("LeanMac-report-log.txt")
            try? Data(await reporter.previewLog().utf8).write(to: url, options: .atomic)
            NSWorkspace.shared.open(url)
        }
    }
}

/// Converts an attached image to PNG or JPEG that fits the report limits: at most `maxImagePixels` on the longer
/// side and `maxImageBytes` in size. Metadata such as GPS location is not copied.
enum ReportImageScaler {
    static func prepare(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: ReportConfig.maxImagePixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let keepPNG = type == UTType.png.identifier
        if keepPNG, let png = encode(image, as: UTType.png, quality: nil), png.count <= ReportConfig.maxImageBytes { return png }
        for quality in [0.85, 0.7, 0.5, 0.35] {
            if let jpeg = encode(image, as: UTType.jpeg, quality: quality), jpeg.count <= ReportConfig.maxImageBytes { return jpeg }
        }
        return nil
    }

    private static func encode(_ image: CGImage, as type: UTType, quality: Double?) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
