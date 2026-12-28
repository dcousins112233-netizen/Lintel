import SwiftUI

extension SystemStats {
    var cpuText: String { cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
    var memoryUsedText: String { String(format: "%.1f", Double(memoryUsed) / 1_073_741_824) }
    var memoryTotalText: String { String(format: "%.0f GB", Double(memoryTotal) / 1_073_741_824) }
}

/// CPU, what kind of memory is in use, and which apps are using it.
/// Changes appear at once: animating these numbers kept the CPU at about 30%.
struct StatsView: View {
    @ObservedObject var stats: SystemStats
    @ObservedObject var apps: AppMemory
    @ObservedObject var mac: MacInfo
    let ink: Color
    let still: Bool

    var body: some View {
        HStack(spacing: 8) {
            tile { cpu }.frame(width: 84)
            tile { memory }.frame(width: 164)
            VStack(spacing: 0) {
                ChoiceRow(choices: [(Side.ram, "RAM"), (.full, "Full"), (.mac, "Mac")], current: mac.isShown ? .mac : apps.showsFull ? .full : .ram, ink: ink, still: still) {
                    mac.isShown = $0 == .mac
                    if $0 != .mac { apps.showsFull = $0 == .full }
                }
                .padding(5)
                if mac.isShown { about } else { list }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ink.opacity(0.06), in: .rect(cornerRadius: 13, style: .continuous))
                .clipShape(.rect(cornerRadius: 13, style: .continuous))
        }
        .foregroundStyle(ink)
        .padding(10)
        .onAppear { apps.begin(); mac.begin() }
        .onDisappear { apps.end(); mac.end() }
    }

    private enum Side { case ram, full, mac }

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
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            SegmentBar(parts: [(stats.cpu ?? 0, 1)], ink: ink).frame(height: 5)
        }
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
    }

    // MARK: Apps

    /// The biggest apps, then the RAM they don't account for. The full figures can add up to more than
    /// the Mac's RAM, so nothing is left over to show there.
    private var rows: [AppUsage] {
        guard !apps.apps.isEmpty else { return [] }
        let top = Array(apps.ranked.filter { $0.id != "macOS" }.prefix(8))
        guard !apps.showsFull else { return top }
        let listed = top.reduce(0) { $0 + $1.ram }
        let rest = stats.memoryUsed > listed ? stats.memoryUsed - listed : 0
        return rest == 0 ? top : top + [AppUsage(id: "rest", name: "Everything else", ram: rest, full: rest, processes: 0)]
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 4) {
                if rows.isEmpty { Text("Measuring…").opacity(0.92).frame(maxWidth: .infinity, alignment: .leading) }
                if !rows.isEmpty {
                    Text(apps.showsFull ? "Includes compressed + disk" : "In RAM right now").font(.system(size: 10, weight: .medium)).opacity(0.85)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(apps.showsFull ? "App memory, including memory that is compressed or on disk" : "App memory in RAM right now")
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
                        Text(Self.size(apps.bytes(app))).monospacedDigit().fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.system(size: 11, weight: .medium))
            // Scrolls edge to edge, so the next row peeks out and shows there's more.
            .padding(.horizontal, 10).padding(.bottom, 9)
        }
        .scrollIndicators(.never)
    }

    // MARK: This Mac

    private var about: some View {
        ScrollView {
            VStack(spacing: 4) {
                if let battery = mac.reading.battery {
                    fact(battery.charging ? "battery.100percent.bolt" : "battery.75percent", "Battery", batteryText(battery))
                    if let health = battery.health { fact("heart.fill", "Health", "\(health)%" + (battery.cycles.map { ", \($0) cycles" } ?? "")) }
                }
                fact("internaldrive.fill", "Disk free", mac.reading.diskTotal > 0 ? disk(mac.reading.diskFree) : "–")
                fact("arrow.down", "Download", mac.speed.map { rate($0.down) } ?? "–")
                fact("arrow.up", "Upload", mac.speed.map { rate($0.up) } ?? "–")
                fact("clock.fill", "Running for", running)
                Button(action: mac.toggleAwake) {
                    fact(mac.isKeptAwake ? "cup.and.saucer.fill" : "cup.and.saucer", "Keep awake", mac.isKeptAwake ? "On" : "Off")
                        .padding(.vertical, 4).padding(.horizontal, 6)
                        .background(ink.opacity(mac.isKeptAwake ? 0.2 : 0.1), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(.rect)
                }
                .buttonStyle(PressStyle(still: still, depth: 0.97))
                .padding(.horizontal, -6)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10).padding(.bottom, 9)
        }
        .scrollIndicators(.never)
    }

    private func fact(_ symbol: String, _ name: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).frame(width: 15, height: 13)
            Text(name)
            Spacer(minLength: 2)
            Text(value).monospacedDigit()
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func batteryText(_ battery: MacInfo.Battery) -> String {
        guard let minutes = battery.minutes else { return "\(battery.percent)%" }
        return "\(battery.percent)%, \(minutes / 60)h \(minutes % 60)m"
    }
    private var running: String {
        let hours = Int(Date().timeIntervalSince(mac.reading.started) / 3600)
        return hours >= 24 ? "\(hours / 24)d \(hours % 24)h" : hours > 0 ? "\(hours)h" : "Under an hour"
    }
    /// Counted in thousands, as Finder does.
    private func disk(_ bytes: Int64) -> String { bytes >= 1_000_000_000_000 ? String(format: "%.1f TB", Double(bytes) / 1e12) : "\(bytes / 1_000_000_000) GB" }
    private func rate(_ bytes: Double) -> String { bytes >= 1e6 ? String(format: "%.1f MB/s", bytes / 1e6) : "\(Int(bytes / 1000)) KB/s" }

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
