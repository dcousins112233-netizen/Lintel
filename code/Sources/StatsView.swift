import SwiftUI

extension SystemStats {
    var cpuText: String { cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
    var memoryUsedText: String { String(format: "%.1f", Double(memoryUsed) / 1_073_741_824) }
    var memoryTotalText: String { String(format: "%.0f GB", Double(memoryTotal) / 1_073_741_824) }
}

/// CPU, what kind of memory is in use, and which apps are using it.
struct StatsView: View {
    @ObservedObject var stats: SystemStats
    @ObservedObject var apps: AppMemory
    let ink: Color
    let still: Bool

    var body: some View {
        HStack(spacing: 8) {
            tile { cpu }.frame(width: 84)
            tile { memory }.frame(width: 164)
            list
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ink.opacity(0.06), in: .rect(cornerRadius: 13, style: .continuous))
                .clipShape(.rect(cornerRadius: 13, style: .continuous))
        }
        .foregroundStyle(ink)
        .padding(10)
        .onAppear { apps.begin() }
        .onDisappear { apps.end() }
    }

    private func tile(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(ink.opacity(0.06), in: .rect(cornerRadius: 13, style: .continuous))
    }

    private var cpu: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("CPU").font(.system(size: 11.5, weight: .semibold)).opacity(0.92)
            Spacer(minLength: 0)
            Text(stats.cpuText).font(.system(size: 25, weight: .semibold).monospacedDigit())
                .contentTransition(still ? .identity : .numericText())
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            SegmentBar(parts: [(stats.cpu ?? 0, 1)], ink: ink).frame(height: 5)
        }
        .animation(still ? nil : .smooth(duration: 0.5), value: stats.cpu)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CPU \(stats.cpuText)")
    }

    // MARK: Breakdown

    private var kinds: [(name: String, bytes: UInt64, shade: Double)] {
        [("Apps", stats.memoryApps, 1), ("macOS core", stats.memoryWired, 0.65), ("Compressed", stats.memoryCompressed, 0.42)]
    }

    private var memory: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("RAM").fontWeight(.semibold).opacity(0.92)
                Spacer(minLength: 0)
                Text("\(stats.memoryUsedText)/\(stats.memoryTotalText)").fontWeight(.semibold).monospacedDigit()
                    .contentTransition(still ? .identity : .numericText())
            }
            .font(.system(size: 11.5))
            Spacer(minLength: 5)
            SegmentBar(parts: kinds.map { (Double($0.bytes) / Double(stats.memoryTotal), $0.shade) }, ink: ink).frame(height: 6)
            Spacer(minLength: 5)
            VStack(spacing: 2) {
                ForEach(kinds, id: \.name) { kind in
                    HStack(spacing: 5) {
                        Circle().fill(ink.opacity(kind.shade)).frame(width: 6, height: 6)
                        Text(kind.name).opacity(0.92)
                        Spacer(minLength: 0)
                        Text(Self.size(kind.bytes)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.system(size: 10.5, weight: .medium))
        }
        .animation(still ? nil : .smooth(duration: 0.5), value: stats.memoryUsed)
    }

    // MARK: Apps

    /// The biggest apps, then whatever RAM they don't account for. Apps can add up to more than the
    /// Mac's RAM, because their figures include memory that is compressed or moved to disk.
    private var rows: [AppUsage] {
        guard !apps.apps.isEmpty else { return [] }
        let top = Array(apps.apps.filter { $0.id != "macOS" }.prefix(8))
        let listed = top.reduce(0) { $0 + $1.bytes }
        let rest = stats.memoryUsed > listed ? stats.memoryUsed - listed : 0
        return rest == 0 ? top : top + [AppUsage(id: "rest", name: "Everything else", bytes: rest, processes: 0)]
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 4) {
                if rows.isEmpty { Text("Measuring…").opacity(0.92).frame(maxWidth: .infinity, alignment: .leading) }
                if !rows.isEmpty {
                    Text("Includes compressed + disk").font(.system(size: 10, weight: .medium)).opacity(0.85)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("App memory, including memory that is compressed or on disk")
                }
                ForEach(rows) { app in
                    HStack(spacing: 6) {
                        Group {
                            if let icon = apps.icon(for: app) {
                                Image(nsImage: icon).resizable()
                            } else {
                                Image(systemName: app.id == "rest" ? "gearshape.2.fill" : "terminal.fill").font(.system(size: 9))
                            }
                        }
                        .frame(width: 15, height: 15)
                        Text(app.name).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 2)
                        Text(Self.size(app.bytes)).monospacedDigit().fixedSize()
                            .contentTransition(still ? .identity : .numericText())
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.system(size: 11, weight: .medium))
            // Scrolls edge to edge, so the next row peeks out and shows there's more.
            .padding(.horizontal, 10).padding(.vertical, 9)
            .animation(still ? nil : .smooth(duration: 0.4), value: apps.apps)
        }
        .scrollIndicators(.never)
    }

    static func size(_ bytes: UInt64) -> String {
        let megabytes = Double(bytes) / 1_048_576
        return megabytes >= 1000 ? String(format: "%.1f GB", megabytes / 1024) : String(format: "%.0f MB", megabytes)
    }
}

private struct SegmentBar: View {
    let parts: [(fraction: Double, shade: Double)]
    let ink: Color

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Rectangle().fill(ink.opacity(0.2))
                HStack(spacing: 1) {
                    ForEach(parts.indices, id: \.self) { index in
                        Rectangle().fill(ink.opacity(parts[index].shade))
                            .frame(width: space.size.width * min(max(parts[index].fraction, 0), 1))
                    }
                }
            }
            .clipShape(.capsule)
        }
    }
}
