import SwiftUI

/// Which speakers and microphone the Mac uses, with a volume for each.
struct SoundView: View {
    @ObservedObject var sound: AudioDevices
    let ink: Color
    let still: Bool

    var body: some View {
        HStack(spacing: 8) {
            column(.output, "Output", on: "speaker.wave.2.fill", off: "speaker.slash.fill")
            column(.input, "Input", on: "mic.fill", off: "mic.slash.fill")
        }
        .foregroundStyle(ink)
        .padding(9)
        .onAppear { sound.begin() }
        .onDisappear { sound.end() }
    }

    private func column(_ side: AudioDevices.Side, _ title: String, on: String, off: String) -> some View {
        let reading = sound.reading(side), muted = reading.muted == true
        return VStack(spacing: 5) {
            HStack(spacing: 7) {
                Button { sound.toggleMute(side) } label: {
                    Image(systemName: muted ? off : on).font(.system(size: 11.5, weight: .semibold))
                        .contentTransition(still ? .identity : .symbolEffect(.replace))
                        .frame(width: 26, height: 20)
                        .glassControl(ink, muted ? 0.3 : 0.06, still: still)
                }
                .buttonStyle(PressStyle(still: still))
                .disabled(reading.muted == nil)
                .help(reading.muted == nil ? "This device can't be muted here" : muted ? "Unmute" : "Mute")
                .accessibilityLabel("\(muted ? "Unmute" : "Mute") \(title.lowercased())")
                if let volume = reading.volume {
                    SliderBar(value: muted ? 0 : volume, ink: ink, label: "\(title) volume") { sound.setVolume($0, for: side) }
                } else {
                    Text("\(title): no volume control").font(.system(size: 11, weight: .medium)).opacity(0.85).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 22)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(reading.devices) { device in row(device, side, device.id == reading.current) }
                    if reading.devices.isEmpty { Text("No \(title.lowercased()) devices").font(.system(size: 11, weight: .medium)).opacity(0.85) }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(ink.opacity(0.06), in: .rect(cornerRadius: 13, style: .continuous))
        .clipShape(.rect(cornerRadius: 13, style: .continuous))
        .animation(still ? nil : .smooth(duration: 0.25), value: reading.current)
    }

    private func row(_ device: AudioDevice, _ side: AudioDevices.Side, _ chosen: Bool) -> some View {
        Button { sound.use(device, for: side) } label: {
            HStack(spacing: 7) {
                Image(systemName: device.symbol).font(.system(size: 11, weight: .semibold)).frame(width: 16)
                Text(device.name).font(.system(size: 11.5, weight: chosen ? .semibold : .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if chosen { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
            }
            .padding(.horizontal, 7).frame(height: 23)
            .background(ink.opacity(chosen ? 0.14 : 0), in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle(still: still, depth: 0.97))
        .help(device.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A slim bar to drag or click, from 0 to 1.
struct SliderBar: View {
    let value: Double
    let ink: Color
    let label: String
    var thickness: CGFloat = 5
    var ended: (Double) -> Void = { _ in }
    let changed: (Double) -> Void

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    var body: some View {
        GeometryReader { space in
            let width = max(space.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.25)).frame(height: thickness)
                Capsule().fill(ink).frame(width: width * min(max(value, 0), 1), height: thickness)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { changed(Self.clamp($0.location.x / width)) }.onEnded { ended(Self.clamp($0.location.x / width)) })
        }
        .frame(minHeight: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let new = min(max(value + (direction == .increment ? 0.05 : -0.05), 0), 1)
            changed(new)
            ended(new)
        }
    }
}

/// A row of choices with the current one filled in.
struct ChoiceRow<Choice: Hashable>: View {
    let choices: [(Choice, String)]
    let current: Choice
    let ink: Color
    let still: Bool
    let choose: (Choice) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.0) { choice, title in
                Button { choose(choice) } label: {
                    Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 20)
                        .contentShape(.capsule)
                }
                .buttonStyle(PressStyle(still: still, depth: 0.96))
                .accessibilityAddTraits(choice == current ? .isSelected : [])
            }
        }
        .background {
            GeometryReader { space in
                let width = (space.size.width - 2 * CGFloat(choices.count - 1)) / CGFloat(max(choices.count, 1))
                Color.clear.frame(width: width, height: space.size.height).glassControl(ink, 0.12, still: still)
                    .offset(x: CGFloat(choices.firstIndex { $0.0 == current } ?? 0) * (width + 2))
            }
            .allowsHitTesting(false)
        }
        .padding(2)
        .background(ink.opacity(0.07), in: .capsule)
        .animation(still ? nil : .smooth(duration: 0.2), value: current)
    }
}
