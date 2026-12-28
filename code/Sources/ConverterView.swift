import SwiftUI

struct ConverterView: View {
    @ObservedObject var converter: Converter
    let ink: Color
    let still: Bool
    let chooseFiles: () -> Void

    var body: some View {
        ZStack {
            switch converter.phase {
            case .empty: start.transition(step)
            case .choosing(let batch): choosing(batch).id(batch.kind).transition(step)
            case .converting(let progress): converting(progress).transition(step)
            case .finished(let result): finished(result).transition(step)
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(still ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.15), value: stage)
    }

    /// Changes only when the screen changes, not on every progress tick.
    private var stage: String {
        switch converter.phase {
        case .empty: return "empty"
        case .choosing(let batch): return "choose \(batch.kind.rawValue)"
        case .converting: return "convert"
        case .finished: return "finished"
        }
    }

    private var step: AnyTransition {
        still ? .opacity : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94)), removal: .opacity)
    }

    private var start: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.down.doc.fill").font(.system(size: 26, weight: .semibold)).frame(width: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Drop files onto the notch").font(.system(size: 14, weight: .semibold))
                Text("Images, audio, video, PDFs and documents").font(.system(size: 12, weight: .medium)).opacity(0.85)
                PillButton(title: "Choose Files…", ink: ink, still: still, wide: false, action: chooseFiles).padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
    }

    private func choosing(_ batch: Converter.Batch) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(batch.kind.symbol, batch.files.count == 1 ? batch.files[0].lastPathComponent : batch.kind.label(batch.files.count),
                   "Saves to \(converter.folderName(batch.kind))" + skippedNote, close: "Cancel")
            Spacer(minLength: 6)
            let formats = converter.formats(for: batch), perRow = formats.count > 5 ? (formats.count + 1) / 2 : formats.count
            VStack(spacing: 6) {
                ForEach(Array(stride(from: 0, to: formats.count, by: max(perRow, 1))), id: \.self) { start in
                    HStack(spacing: 6) {
                        ForEach(formats[start..<min(start + perRow, formats.count)], id: \.self) { format in
                            PillButton(title: format.title, ink: ink, still: still, wide: true, height: formats.count > 5 ? 28 : 30) { converter.choose(format) }
                                .accessibilityLabel(format == .words ? "Get the text out" : "Convert to \(format.title)")
                        }
                    }
                }
            }
        }
        .padding(12)
    }

    private var skippedNote: String {
        converter.skipped.isEmpty ? "" : " · \(converter.skipped.count) skipped"
    }

    private func converting(_ progress: Converter.Progress) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("arrow.triangle.2.circlepath", progress.total == 1 ? "Converting" : "Converting \(progress.number) of \(progress.total)",
                   progress.name, close: "Stop converting")
            Spacer(minLength: 6)
            HStack(spacing: 10) {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.25))
                        Capsule().fill(ink).frame(width: max(6, space.size.width * progress.fraction))
                    }
                }
                .frame(height: 6)
                Text("\(Int((progress.fraction * 100).rounded()))%").font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .frame(width: 38, alignment: .trailing)
            }
            .animation(still ? nil : .smooth(duration: 0.9), value: progress.fraction)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Conversion progress")
            .accessibilityValue("\(Int(progress.fraction * 100)) percent")
            Spacer(minLength: 6)
        }
        .padding(12)
    }

    private func finished(_ result: Converter.Result) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(result.saved.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.circle.fill", summary(result),
                   result.failures.isEmpty ? result.saved.last?.lastPathComponent ?? "" : nil, close: "Done",
                   // With problems to list, the button moves up here to leave them room.
                   showInFinder: !result.saved.isEmpty && !result.failures.isEmpty)
            if !result.failures.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(result.failures) { failure in
                            Text("\(failure.name): \(failure.reason)").lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium)).opacity(0.9)
                }
                .padding(.top, 4)
            }
            if !result.saved.isEmpty, result.failures.isEmpty {
                Spacer(minLength: 6)
                PillButton(title: "Show in Finder", ink: ink, still: still, wide: false, action: converter.showInFinder)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(12)
    }

    private func summary(_ result: Converter.Result) -> String {
        let saved = result.saved.count, failed = result.failures.count
        if saved == 0 { return "Nothing was converted" }
        return "\(saved) converted" + (failed == 0 ? "" : ", \(failed) not")
    }

    private func header(_ symbol: String, _ title: String, _ detail: String?, close: String, showInFinder: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(width: 26, height: 26).accessibilityHidden(true)
                .symbolEffect(.rotate, isActive: converter.isConverting && !still)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                if let detail { Text(detail).font(.system(size: 12, weight: .medium)).opacity(0.85) }
            }
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            if showInFinder {
                PillButton(title: "Show in Finder", ink: ink, still: still, wide: false, action: converter.showInFinder).fixedSize()
            }
            Button(action: converter.dismiss) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 26, height: 26).contentShape(.rect)
            }
            .buttonStyle(PressStyle(still: still))
            .accessibilityLabel(close)
        }
    }
}

struct PillButton: View {
    let title: String
    let ink: Color
    let still: Bool
    let wide: Bool
    var height: CGFloat = 30
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 14).frame(maxWidth: wide ? .infinity : nil, minHeight: height)
                .glassControl(ink, still: still)
        }
        .buttonStyle(PressStyle(still: still, depth: 0.95))
    }
}

/// Shown while files are over the island: left holds them, right converts them.
struct DropZones: View {
    let zone: DropZone?
    let canConvert: Bool
    let ink: Color
    let still: Bool

    var body: some View {
        HStack(spacing: 8) {
            target(.hold, "tray.and.arrow.down.fill", "Hold", "Keep them here")
            target(.convert, "arrow.triangle.2.circlepath", "Convert", canConvert ? "Change the format" : "Busy converting")
        }
        .foregroundStyle(ink)
        .padding(10)
        .animation(still ? .easeOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.25), value: zone)
    }

    private func target(_ kind: DropZone, _ symbol: String, _ title: String, _ detail: String) -> some View {
        let active = zone == kind && (kind == .hold || canConvert)
        return VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 21, weight: .semibold)).frame(height: 28)
                .offset(y: active && !still ? -2 : 0)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 11, weight: .medium)).opacity(0.92)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ink.opacity(active ? 0.12 : 0.04), in: .rect(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(ink.opacity(active ? 1 : 0.45), style: StrokeStyle(lineWidth: active ? 2 : 1.5, dash: active ? [] : [6, 5]))
        }
        .scaleEffect(active && !still ? 1.02 : 1)
    }
}
