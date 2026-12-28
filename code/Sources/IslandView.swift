import SwiftUI

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var settings: AppSettings
    let player: SpotifyPlayer
    @ObservedObject var converter: Converter
    let stats: SystemStats
    let shelf: FileShelf
    let extras: Extras
    let layout: IslandLayout
    let openSettings: () -> Void
    let chooseFiles: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var solid: Bool { systemReduceTransparency || LaunchOptions.reduceTransparency }
    private var still: Bool { systemReduceMotion || LaunchOptions.reduceMotion }

    var body: some View {
        MorphingIsland(progress: model.isOpen ? 1 : 0, wing: model.wing, isMounted: model.isMounted, layout: layout, still: still, activity: extras.activity,
                       surface: surface, content: content)
            .animation(motion, value: model.isOpen)
            .animation(still ? nil : .spring(duration: 0.45, bounce: 0.2), value: model.wing)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var motion: Animation {
        if still { return .easeOut(duration: 0.15) }
        return model.isOpen ? .spring(duration: 0.5, bounce: 0.14) : .smooth(duration: 0.26)
    }

    @ViewBuilder private func surface(_ shape: UnevenRoundedRectangle) -> some View {
        if solid {
            shape.fill(colorScheme == .dark ? Color(white: 0.11) : Color(white: 0.96))
        } else {
            ZStack {
                Color.clear.glassEffect(.clear, in: shape)
                shape.fill(tintColor.opacity(Legibility.coverage(opacity: settings.opacity, highContrast: contrast == .increased)))
            }
        }
    }

    private var tintColor: Color { colorScheme == .dark ? .black : .white }
    private var ink: Color { colorScheme == .dark ? .white : .black }
    private var halo: Color {
        solid ? .clear : tintColor.opacity(Legibility.halo(opacity: settings.opacity, highContrast: contrast == .increased))
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .home: HomeView(model: model, player: player, converter: converter, stats: stats, shelf: shelf, extras: extras, ink: ink, still: still)
        case .calendar: CalendarView(feed: extras.calendar, composer: extras.composer, ink: ink, still: still)
        case .timer: TimerView(countdown: extras.countdown, stopwatch: extras.stopwatch, ink: ink, still: still)
        case .notes: NotesView(notes: extras.notes, ink: ink, still: still)
        case .mirror: MirrorView(mirror: extras.mirror, ink: ink, still: still)
        case .clipboard: ClipboardView(history: extras.clipboard, ink: ink, still: still)
        case .files: FilesView(shelf: shelf, ink: ink, still: still) { urls in converter.add(urls); model.page = .convert }
        case .music: PlayerView(player: player, lyrics: extras.lyrics, ink: ink, still: still)
        case .sound: SoundView(sound: extras.sound, ink: ink, still: still)
        case .convert: ConverterView(converter: converter, ink: ink, still: still, chooseFiles: chooseFiles)
        case .system: StatsView(stats: stats, apps: stats.apps, mac: extras.mac, ink: ink, still: still)
        }
    }

    private var pageTransition: AnyTransition {
        still ? .opacity : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.95)), removal: .opacity)
    }

    private var content: some View {
        ZStack {
            if model.dropZone != nil {
                DropZones(zone: model.dropZone, canConvert: !converter.isConverting, ink: ink, still: still).transition(pageTransition)
            } else {
                ZStack { page.id(model.page).transition(pageTransition) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, model.page.pair == nil ? 0 : 37)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .halo(halo)
        .animation(still ? .easeOut(duration: 0.15) : .smooth(duration: 0.3), value: model.page)
        .animation(still ? .easeOut(duration: 0.15) : .smooth(duration: 0.3), value: model.dropZone != nil)
            .padding(10)
            .padding(.top, layout.contentInset)
            .frame(width: layout.expanded.width, height: layout.expanded.height)
            // Outside the swapping pages: a click was lost if the old page finished fading during it.
            .overlay(alignment: .leading) {
                if model.dropZone == nil, let pair = model.page.pair {
                    PairSwitch(model: model, pair: pair, ink: ink, still: still) { ColorPicker.pick { [extras] in extras.activity.show($0, for: 3) } }
                        .halo(halo).padding(.leading, 19).padding(.top, layout.contentInset)
                }
            }
            .overlay(alignment: .top) {
                MenuStrip(model: model, ink: ink, still: still, openSettings: openSettings)
                    .halo(halo)
                    .frame(height: layout.contentInset)
                    // The content's 10-point padding starts below this strip; share the gap when floating.
                    .offset(y: layout.isNotch ? 2 : 6)
            }
    }
}

/// Grows the island out of the notch. Size, corners, glass, content and the black cover all
/// follow one animated number, so nothing can arrive early or drift apart, and reversing
/// halfway simply runs the same motion backwards.
private struct MorphingIsland<Surface: View, Content: View>: View, @preconcurrency Animatable {
    var progress: CGFloat
    var wing: CGFloat
    let isMounted: Bool
    let layout: IslandLayout
    let still: Bool
    let activity: LiveActivity
    @ViewBuilder let surface: (UnevenRoundedRectangle) -> Surface
    let content: Content

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, wing) }
        set { progress = newValue.first; wing = newValue.second }
    }

    var body: some View {
        // Reduce Motion: nothing grows, the open island just fades in over the notch.
        let growth = still ? 1 : progress
        let closed = layout.closedSize(wing: wing)
        let size = CGSize(width: mix(closed.width, layout.expanded.width, growth),
                          height: mix(closed.height, layout.expanded.height, growth))
        ZStack(alignment: .top) {
            // Over a notch the black can stay; a floating pill has to fade away.
            if still { cover(closed, growth: 0).opacity(layout.isNotch ? 1 : 1 - progress) }
            if isMounted {
                let shape = outline(growth)
                surface(shape)
                    .frame(width: size.width, height: size.height)
                    .opacity(still ? progress : 1)
                // Always laid out at full size and revealed by the growing shape, so it never reflows.
                content
                    .scaleEffect(still ? 1 : mix(0.93, 1, min(growth, 1)), anchor: .top)
                    .opacity(still ? progress : ramp(0.35, 0.9))
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .clipShape(shape)
            }
            if !still { cover(size, growth: growth).opacity(1 - ramp(0.12, 0.7)) }
            if wing > 1, progress < 0.31 || still {
                WingView(activity: activity, wing: wing, still: still)
                    .frame(width: closed.width, height: closed.height)
                    .clipped()
                    .opacity(1 - ramp(0, 0.3))
                    .allowsHitTesting(false)
            }
        }
    }

    /// Solid black, so the closed island disappears into the notch.
    private func cover(_ size: CGSize, growth: CGFloat) -> some View {
        outline(growth).fill(.black).frame(width: size.width, height: size.height).allowsHitTesting(false)
    }

    private func outline(_ growth: CGFloat) -> UnevenRoundedRectangle {
        let radius = max(0, mix(10, 28, growth)), top = layout.isNotch ? 0 : radius
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: radius,
                                      bottomTrailingRadius: radius, topTrailingRadius: top, style: .continuous)
    }

    private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    /// 0 before `start`, 1 after `end`, eased in between.
    private func ramp(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
        let t = min(max((progress - start) / (end - start), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
