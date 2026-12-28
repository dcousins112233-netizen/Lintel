import AppKit
import SwiftUI

struct FilesView: View {
    @ObservedObject var shelf: FileShelf
    let ink: Color
    let still: Bool
    var airDrop: ([URL]) -> Void = { AirDrop.shared.send($0) }
    var convert: ([URL]) -> Void = { _ in }

    init(shelf: FileShelf, ink: Color, still: Bool, convert: @escaping ([URL]) -> Void = { _ in }) {
        self.shelf = shelf
        self.ink = ink
        self.still = still
        self.convert = convert
    }

    var body: some View {
        ZStack {
            if shelf.files.isEmpty {
                empty.transition(.opacity)
            } else {
                list.transition(.opacity)
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(still ? .easeOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.15), value: shelf.files.map(\.id))
        .onAppear { shelf.refresh() }
    }

    private var empty: some View {
        HStack(spacing: 14) {
            Image(systemName: "tray.fill").font(.system(size: 25, weight: .semibold)).frame(width: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("No files held").font(.system(size: 14, weight: .semibold))
                Text("Drag files onto the notch to keep them handy.").font(.system(size: 12, weight: .medium)).opacity(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(shelf.files.count == 1 ? "1 file held" : "\(shelf.files.count) files held").font(.system(size: 13, weight: .semibold))
                Text(shelf.note ?? "Drag out to use").font(.system(size: 11.5, weight: .medium)).opacity(0.85).lineLimit(1)
                Spacer(minLength: 0)
                if shelf.files.contains(where: { !$0.isMissing }) {
                    PillButton(title: "AirDrop", ink: ink, still: still, wide: false, height: 24) {
                        shelf.refresh { airDrop(shelf.files.filter { !$0.isMissing }.map(\.url)) }
                    }
                    .accessibilityHint("Choose who to send the held files to")
                    PillButton(title: shelf.isZipping ? "Zipping…" : "Zip", ink: ink, still: still, wide: false, height: 24, action: shelf.zip)
                        .disabled(shelf.isZipping)
                        .accessibilityHint("Makes one new zip file from the held files")
                }
                PillButton(title: "Clear All", ink: ink, still: still, wide: false, height: 24, action: shelf.clear)
                    .accessibilityHint("Stops holding every file. The files themselves aren't deleted.")
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(shelf.files) { file in
                        cell(file).transition(still ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func cell(_ file: HeldFile) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 3) {
                Group {
                    if let image = shelf.thumbnails[file.id] {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: file.isMissing ? "questionmark" : "doc").font(.system(size: 22))
                    }
                }
                .frame(width: 60, height: 42)
                Text(file.isMissing ? "Not found" : file.name).font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1).truncationMode(.middle).frame(width: 72)
            }
            .opacity(file.isMissing ? 0.85 : 1)
            .overlay { if !file.isMissing { DragHandle(url: file.url, image: shelf.thumbnails[file.id]) } }
            .help(file.url.path)
            .accessibilityLabel(file.isMissing ? "\(file.name), not found" : file.name)
            VStack(spacing: 5) {
                Button { shelf.remove(file.id) } label: { dot("xmark") }
                    .buttonStyle(PressStyle(still: still))
                    .accessibilityLabel("Stop holding \(file.name)")
                if !file.isMissing {
                    Menu {
                        Button("Open") { NSWorkspace.shared.open(file.url) }
                        Button("Quick Look") { QuickLook.shared.show([file.url]) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                        Divider()
                        Button("Copy File") { shelf.copy(file.url as NSURL) }
                        Button("Copy Path") { shelf.copy(file.url.path as NSString) }
                        Divider()
                        Button("AirDrop…") { airDrop([file.url]) }
                        Button("Convert…") { convert([file.url]) }
                    } label: { dot("ellipsis") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("More for \(file.name)")
                }
            }
        }
        .padding(.leading, 5).padding([.trailing, .vertical], 4)
        .background(ink.opacity(0.06), in: .rect(cornerRadius: 11, style: .continuous))
    }
}

private extension FilesView {
    func dot(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 8.5, weight: .heavy))
            .frame(width: 18, height: 18).background(ink.opacity(0.14), in: .circle).contentShape(.circle)
    }
}

/// An invisible layer over a thumbnail that starts a real file drag.
struct DragHandle: NSViewRepresentable {
    let url: URL
    let image: NSImage?

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) { view.url = url; view.image = image }

    final class HandleView: NSView {
        var url: URL?
        var image: NSImage?
        private var pressed: NSPoint?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { pressed = event.locationInWindow }
        override func mouseUp(with event: NSEvent) {
            pressed = nil
            if event.clickCount == 2, let url { NSWorkspace.shared.open(url) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let url, let start = pressed,
                  hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3 else { return }
            pressed = nil
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let picture = image ?? NSWorkspace.shared.icon(forFile: url.path)
            let scale = min(56 / max(picture.size.width, 1), 44 / max(picture.size.height, 1))
            let size = NSSize(width: picture.size.width * scale, height: picture.size.height * scale)
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), contents: picture)
            DragOutSource.shared.view = self
            beginDraggingSession(with: [item], event: event, source: DragOutSource.shared)
        }
    }
}
