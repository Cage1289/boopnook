import SwiftUI
import RimCore
import RimModules

/// What the island's view needs besides the brain.
@MainActor @Observable
final class IslandStage {
    var data = PanelData()
    var accent = AccentTheme.aurora
    var notchWidth: CGFloat = 185
    var barHeight: CGFloat = 32
    var hasNotch = true
    var gaze = CGPoint.zero
    var isBlinking = false
    var pet = PetKind.eyes
    var outfit = Outfit.none
    /// The item just copied, so its row can say so.
    var copied: UUID?

    var contents: IslandLayout.Contents {
        let track = data.nowPlaying
        return IslandLayout.Contents(apps: data.apps?.count, files: data.files?.count ?? 0, clips: data.clips?.count,
                                     hasSoundNote: data.mixerNote != nil || data.apps?.contains { $0.status == .listening } ?? false,
                                     hasTrack: track != nil,
                                     hasScrubber: track?.duration != nil && track?.position != nil,
                                     hasPet: pet != .eyes, sessions: data.jump?.sessions.count,
                                     hasOutputs: (data.outputs?.count ?? 0) > 1)
    }

    func layout(_ brain: IslandBrain) -> IslandLayout {
        IslandLayout.make(mode: brain.mode, content: brain.content, tab: brain.tab,
                          notchWidth: notchWidth, barHeight: barHeight, contents: contents,
                          hasCompanion: brain.companion != nil)
    }
}

struct IslandRoot: View {
    let brain: IslandBrain
    let stage: IslandStage
    let perform: @MainActor (PanelAction) -> Void

    @Namespace private var space
    @State private var isTargeted = false

    private var accent: AccentTheme { stage.accent }
    private var data: PanelData { stage.data }

    var body: some View {
        let layout = stage.layout(brain)
        let outer = CGSize(width: layout.size.width + 2 * layout.flare, height: layout.size.height)
        ZStack(alignment: .top) {
            // Behind the island, so the bubble slides out from under it.
            goo(layout)
            bubble(layout)
            IslandShape(flare: layout.flare, radius: layout.radius)
                .fill(.black)
                .frame(width: outer.width, height: outer.height)
                .shadow(color: .black.opacity(brain.mode == .open ? 0.32 : brain.mode == .peek ? 0.24 : 0),
                        radius: 18, y: 8)
                .contentShape(Rectangle())
                .onTapGesture { brain.click() }
            night(layout).frame(width: outer.width, height: outer.height)
                .clipShape(IslandShape(flare: layout.flare, radius: layout.radius))
                .allowsHitTesting(false)

            pages
                .frame(width: layout.size.width, height: layout.size.height, alignment: .top)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: layout.radius,
                                                  bottomTrailingRadius: layout.radius, style: .continuous))

            rim(layout).frame(width: outer.width, height: outer.height).allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .fontDesign(.rounded)
        .environment(\.petDress, PetDress(outfit: stage.outfit, tint: accent))
        .environment(\.islandKeepOpen) { brain.click() }
        .animation(IslandMotion.split, value: layout.bubble)
        .animation(brain.mode == .rest ? IslandMotion.shrink : IslandMotion.grow, value: brain.mode)
        .animation(IslandMotion.morph, value: brain.content)
        .animation(IslandMotion.morph, value: brain.tab)
        .animation(IslandMotion.morph, value: stage.contents)
        .modifier(FileDrop(isTargeted: $isTargeted) { perform(.dropFiles([$0])) })
        .onChange(of: isTargeted) { _, over in brain.dragChanged(isOver: over) }
    }

    /// The theme's evening, coming up from the bottom of the open island. The
    /// top stays black, to go on being part of the notch. Always present, so it
    /// grows with the island; what drifts is only there while it is open.
    private func night(_ layout: IslandLayout) -> some View {
        let look = accent.look, isOpen = brain.mode == .open
        let top = max(0.4, min(0.9, (stage.barHeight + 6) / max(1, layout.size.height)))
        return ZStack(alignment: .bottom) {
            LinearGradient(stops: [.init(color: look.night.opacity(0), location: top), .init(color: look.night, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            Diorama.Hill(peak: 0.72, height: 0.3).fill(look.colors[1].opacity(look.drift == .nothing ? 0 : 0.06))
            Diorama.Hill(peak: 0.22, height: 0.2).fill(look.colors[0].opacity(look.drift == .nothing ? 0 : 0.06))
            if isOpen, look.drift != .nothing {
                Drifting(theme: accent, strength: look.drift == .clouds ? 0.14 : 0.4)
                    .padding(.top, stage.barHeight + 4)
                    .transition(.opacity.animation(.easeOut(duration: 0.5)))
            }
        }
        .opacity(isOpen ? 1 : 0)
    }

    // MARK: the rim

    /// Whatever is going on lends the edge its colour. How far along it is, is
    /// for the ring, the bar or the scrubber to say.
    private var glint: Color {
        switch brain.content {
        case .media(let track) where track.isPlaying: return ArtCache.tint(track, accent: accent).opacity(0.7)
        case .activity: return accent.lead.opacity(0.7)
        case .idle, .hud, .media: return .white.opacity(0.17)
        }
    }

    /// The edge: a hairline that catches the light along the bottom and is gone
    /// before it reaches the top of the screen. It has no timing of its own, so it
    /// cannot drift off the shape it outlines, and it is always present, so it
    /// changes size with the rest instead of appearing as a ghost outline.
    private func rim(_ layout: IslandLayout) -> some View {
        IslandShape(flare: layout.flare, radius: layout.radius, isClosed: false, inset: 0.5)
            .stroke(LinearGradient(stops: [.init(color: glint.opacity(0), location: 0.3), .init(color: glint, location: 1)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 1)
    }

    // MARK: the bubble

    private var bubbleSize: CGFloat { stage.barHeight - 2 }

    private func separation(_ layout: IslandLayout) -> CGFloat {
        layout.bubble != nil ? IslandLayout.bubbleGap + bubbleSize / 2 : -bubbleSize / 2 - 6
    }

    private func goo(_ layout: IslandLayout) -> some View {
        Goo(separation: separation(layout), diameter: bubbleSize)
            .offset(x: layout.size.width / 2 - Goo.edge + Goo.width / 2, y: -5)
            .allowsHitTesting(false)
    }

    /// Always there, tucked under the island until it has something to hold.
    private func bubble(_ layout: IslandLayout) -> some View {
        let activity = brain.companion
        return ZStack {
            Circle().fill(.black)
            // Never inserted or removed, or they would jump ahead of the circle.
            Group {
                Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1)
                ring(activity?.progress ?? 0.25, size: bubbleSize - 9)
                Text(minutesLeft(activity?.title ?? ""))
                    .font(.system(size: 8.5, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }
            .opacity(activity == nil ? 0 : 1)
        }
        .frame(width: bubbleSize, height: bubbleSize)
        .contentShape(Circle())
        .onTapGesture { brain.click() }
        .help(activity?.title ?? "")
        // Everything inside moves as one, new digits included.
        .geometryGroup()
        .offset(x: layout.size.width / 2 + separation(layout))
        .allowsHitTesting(layout.bubble != nil)
    }

    private func minutesLeft(_ title: String) -> String {
        guard let time = title.split(separator: " ").last, let minutes = time.split(separator: ":").first
        else { return "" }
        return String(minutes)
    }

    // MARK: pages

    @ViewBuilder private var pages: some View {
        ZStack(alignment: .top) {
            switch brain.mode {
            case .rest: wings.transition(.materialize)
            case .curious: curious.transition(.materialize)
            case .peek: peek.transition(.materialize)
            case .open: open.transition(.materialize)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var wings: some View {
        let resting = brain.content == .idle && stage.pet != .eyes
        let wing = resting ? IslandLayout.petWing : IslandLayout.wingWidth(for: brain.content)
        HStack(spacing: 0) {
            Group {
                switch brain.content {
                case .media(let track):
                    ArtTile(track: track, accent: accent, size: 21).matchedGeometryEffect(id: "art", in: space)
                        .saturation(track.isPlaying ? 1 : 0.3)
                case .activity(_, let progress):
                    ring(progress ?? 0.25, size: 15)
                case .idle where resting:
                    Mascot(pet: stage.pet, mood: petMood, isBlinking: stage.isBlinking, size: 21)
                        .matchedGeometryEffect(id: "pet", in: space)
                default: EmptyView()
                }
            }
            .frame(width: wing)
            Spacer(minLength: 0)
            Group {
                switch brain.content {
                case .media(let track):
                    Equalizer(isPlaying: track.isPlaying, colour: ArtCache.tint(track, accent: accent))
                        .matchedGeometryEffect(id: "eq", in: space)
                case .activity(let title, _):
                    Text(title.split(separator: " ").last.map(String.init) ?? "…")
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                default: EmptyView()
                }
            }
            .frame(width: wing)
        }
        .frame(height: stage.barHeight)
        .contentShape(Rectangle())
        .onTapGesture { brain.click() }
    }

    /// The pointer is close: the wings stay, and the eyes look out below them.
    private var curious: some View {
        VStack(spacing: 0) {
            // The pet climbs down out of its wing.
            if brain.content == .idle { Color.clear.frame(height: stage.barHeight) } else { wings }
            Mascot(pet: stage.pet, mood: eyeMood, gaze: stage.gaze, isBlinking: stage.isBlinking,
                   size: stage.pet == .eyes ? 11 : 27, headphones: headphones, isPettable: true)
                .matchedGeometryEffect(id: "pet", in: space)
                .frame(maxHeight: .infinity)
                .padding(.bottom, 3)
        }
        .contentShape(Rectangle())
        .onTapGesture { brain.click() }
    }

    /// The eyes put headphones on while something plays.
    private var headphones: Color? {
        if case .media(let track) = brain.content, track.isPlaying { return ArtCache.tint(track, accent: accent) }
        return nil
    }

    private var eyeMood: RimEyes.Mood {
        if let battery = data.battery, !battery.onPower, battery.level <= 0.2 { return .sleepy }
        return brain.pointer == .over ? .happy : .awake
    }

    /// Pets keep their own hours when left alone.
    private var petMood: RimEyes.Mood {
        let hour = Calendar.current.component(.hour, from: Date())
        return brain.pointer == .away && (hour >= 23 || hour < 6) ? .sleepy : eyeMood
    }

    private var peek: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: stage.barHeight)
            peekRow.padding(.horizontal, 20).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 4)
        }
        .contentShape(Rectangle())
        .onTapGesture { brain.click() }
    }

    @ViewBuilder private var peekRow: some View {
        switch brain.content {
        case .idle:
            EmptyView()
        case .media(let track):
            let tint = ArtCache.tint(track, accent: accent)
            HStack(spacing: 12) {
                ArtTile(track: track, accent: accent, size: 40).matchedGeometryEffect(id: "art", in: space)
                    .shadow(color: tint.opacity(0.5), radius: 8)
                titles(track.title, track.artist)
                Spacer(minLength: 6)
                Equalizer(isPlaying: track.isPlaying, colour: tint).matchedGeometryEffect(id: "eq", in: space)
            }
        case .activity(let title, let progress):
            HStack(spacing: 11) {
                ring(progress ?? 0.25, size: 22)
                Text(title).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText(countsDown: true)).lineLimit(1)
                Spacer(minLength: 6)
                Mascot(pet: stage.pet, mood: .happy, size: stage.pet == .eyes ? 9 : 27)
            }
        case .hud(let hud):
            switch hud.kind {
            case .charging: power(hud)
            case .volume, .brightness: level(hud)
            case .device: device(hud)
            case .meeting: meeting(hud)
            case .message:
                HStack(spacing: 11) {
                    Image(systemName: "sparkle").font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent.lead).frame(width: 22)
                    Text(hud.text).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Mascot(pet: stage.pet, mood: hud.text.hasPrefix("Shelved") ? .wink : .happy,
                           size: stage.pet == .eyes ? 10 : 29)
                }
            }
        }
    }

    /// Headphones, just arrived.
    private func device(_ hud: HUDState) -> some View {
        HStack(spacing: 12) {
            Image(systemName: hud.symbol ?? "headphones").font(.system(size: 24, weight: .medium))
                .foregroundStyle(accent.gradient).frame(width: 34)
            titles(hud.text, "Connected")
            Spacer(minLength: 6)
            if let level = hud.level {
                Text("\(Int((level * 100).rounded()))%").font(.system(size: 12, weight: .bold)).monospacedDigit()
                ring(level, size: 22)
            }
        }
    }

    private func meeting(_ hud: HUDState) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar").font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent.gradient).frame(width: 28)
            titles(hud.text, "Starting now")
            Spacer(minLength: 6)
            if let call = hud.link {
                JoinButton(accent: accent) { perform(.join(call)) }.buttonStyle(SquishButtonStyle())
            }
        }
    }

    private func level(_ hud: HUDState) -> some View {
        let amount = hud.level ?? 0
        return HStack(spacing: 11) {
            Image(systemName: symbol(hud))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent.lead)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(accent.gradient).frame(width: max(8, geometry.size.width * amount))
                }
            }
            .frame(height: 8)
            Text("\(Int((amount * 100).rounded()))")
                .font(.system(size: 17, weight: .bold)).monospacedDigit()
                .contentTransition(.numericText(value: amount))
                .frame(width: 34, alignment: .trailing)
        }
    }

    /// Charging and battery news: what happened on one side, how full on the other.
    private func power(_ hud: HUDState) -> some View {
        let amount = hud.level ?? 0
        let isLow = hud.text.hasPrefix("Battery low")
        let colour: Color = isLow ? .orange : .green
        return HStack(spacing: 10) {
            Text(hud.text.split(separator: " ").dropLast().joined(separator: " "))
                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Mascot(pet: stage.pet, mood: isLow ? .sleepy : .happy, size: stage.pet == .eyes ? 9 : 25)
            Spacer(minLength: 6)
            Text("\(Int((amount * 100).rounded()))%")
                .font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(colour)
            HStack(spacing: 1.5) {
                RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.45), lineWidth: 1.2)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2).fill(colour)
                            .frame(width: max(3, 24 * amount)).padding(2)
                    }
                    .frame(width: 28, height: 14)
                Capsule().fill(.white.opacity(0.45)).frame(width: 2, height: 5)
            }
        }
    }

    private func symbol(_ hud: HUDState) -> String {
        switch hud.kind {
        case .volume:
            let level = hud.level ?? 0
            return level == 0 ? "speaker.slash.fill" : level < 0.34 ? "speaker.wave.1.fill"
                : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        case .brightness: return "sun.max.fill"
        case .charging: return "bolt.fill"
        case .message, .device, .meeting: return "sparkle"
        }
    }

    // MARK: open

    private var open: some View {
        VStack(spacing: 0) {
            header.frame(height: stage.barHeight)
            Group {
                switch brain.tab {
                case .home: home.transition(.materialize)
                case .today:
                    TodayPage(data: data, accent: accent, perform: perform).transition(.materialize)
                case .mirror: MirrorPage(accent: accent, pet: stage.pet).transition(.materialize)
                case .jump:
                    JumpPage(list: data.jump, accent: accent, perform: perform).transition(.materialize)
                case .sound: sound.transition(.materialize)
                case .shelf: shelf.transition(.materialize)
                case .clips: clips.transition(.materialize)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .buttonStyle(SquishButtonStyle())
    }

    /// Tabs and status sit either side of the notch, never under it.
    private var header: some View {
        let side = (IslandLayout.openWidth - stage.notchWidth) / 2
        return HStack(spacing: 0) {
            // Six tabs have to fit beside the notch.
            HStack(spacing: 1) {
                ForEach(IslandBrain.Tab.pages, id: \.self) { tab in
                    Button { brain.tab = tab } label: {
                        Image(systemName: icon(tab))
                            .font(.system(size: 11.5, weight: .semibold))
                            .opacity(brain.tab == tab ? 1 : 0.45)
                            .frame(width: 25, height: 22)
                            .background {
                                if brain.tab == tab {
                                    Capsule().fill(.white.opacity(0.16)).matchedGeometryEffect(id: "tab", in: space)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .help(tab.rawValue.capitalized)
                }
            }
            .padding(.leading, 10)
            .frame(width: side, alignment: .leading)
            Color.clear.frame(width: stage.notchWidth)
            HStack(spacing: 9) {
                if brain.tab == .home, data.nowPlaying != nil, let focus = data.focus {
                    HStack(spacing: 3) {
                        Image(systemName: "timer").foregroundStyle(accent.lead)
                        Text(focus.split(separator: " ").last.map(String.init) ?? "").monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                    }
                    .font(.system(size: 11, weight: .semibold)).opacity(0.85).fixedSize()
                }
                if let battery = data.battery {
                    HStack(spacing: 3) {
                        if battery.isCharging { Image(systemName: "bolt.fill").foregroundStyle(accent.lead) }
                        Text("\(Int((battery.level * 100).rounded()))%").monospacedDigit()
                    }
                    .font(.system(size: 11, weight: .semibold)).opacity(0.75).fixedSize()
                }
                if brain.isPinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(accent.lead) }
                Button { perform(.openPanel) } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .semibold)).opacity(0.7)
                }.help("All controls")
            }
            .padding(.trailing, 14)
            .frame(width: side, alignment: .trailing)
        }
    }

    private func icon(_ tab: IslandBrain.Tab) -> String {
        switch tab {
        case .home: return "house.fill"
        case .today: return "checklist"
        case .mirror: return "video.fill"
        case .jump: return "square.grid.2x2.fill"
        case .sound: return "speaker.wave.2.fill"
        case .shelf: return "tray.full.fill"
        case .clips: return "doc.on.clipboard.fill"
        }
    }

    @ViewBuilder private var home: some View {
        if let track = data.nowPlaying {
            PlayerCard(track: track, data: data, accent: accent, space: space, perform: perform)
        } else {
            VStack(spacing: 10) {
                hello.frame(height: 48).rise(0)
                HStack(spacing: 8) {
                    ForEach(RimScene.all) { scene in
                        let isOn = data.scene == scene
                        Button { perform(.scene(scene)) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: scene.symbol)
                                Text(scene.title)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isOn ? .black : .white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background { pill(isOn) }
                        }
                    }
                }
                .animation(IslandMotion.pop, value: data.scene)
                .rise(1)
                focusRow.frame(height: 30).rise(2)
            }
        }
    }

    private var hello: some View {
        HStack(spacing: 14) {
            Mascot(pet: stage.pet, mood: eyeMood == .sleepy ? .sleepy : .awake, gaze: stage.gaze,
                   isBlinking: stage.isBlinking, size: stage.pet == .eyes ? 14 : 38, isPettable: true)
                .padding(.leading, 6)
            titles(data.isPrivate ? "Hidden while you share" : greeting, petLine)
            Spacer()
            // A pet kept at the notch is one click from going out to play.
            if !data.isPrivate, data.pet != .eyes, !data.petRoams {
                Button { perform(.enable(PetCompanion.id)) } label: {
                    Label("Let \(data.pet.name) out", systemImage: "pawprint.fill")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(Capsule().fill(accent.gradient))
                        .foregroundStyle(.black)
                }
                .padding(.trailing, 4)
            }
        }
    }

    private var petLine: String {
        if let next = data.events?.first, next.start.timeIntervalSinceNow < 12 * 3600 {
            return next.start <= Date() ? "\(next.title), now"
                : "\(next.title) at \(next.start.formatted(date: .omitted, time: .shortened))"
        }
        // The pet is out on the screen, so the island has only its eyes.
        if data.petRoams, data.pet != .eyes, stage.pet == .eyes { return "\(data.pet.name) is out playing" }
        return stage.pet == .eyes ? "Nothing playing just now" : "\(stage.pet.name) says \(stage.pet.sound.lowercased())"
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        case 18..<23: return "Good evening"
        default: return "Up late?"
        }
    }

    private var focusRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "timer").foregroundStyle(accent.lead).font(.system(size: 13, weight: .semibold))
            if let title = data.focus {
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                Spacer()
                chip("End") { perform(.endFocus) }
            } else {
                ForEach([5, 25, 50], id: \.self) { minutes in
                    chip("\(minutes) min") { perform(.startFocus(minutes)) }
                }
                Spacer()
            }
            Button { perform(.toggleKeepAwake) } label: {
                let isOn = data.keepingAwake == true
                Image(systemName: isOn ? "eye.fill" : "moon.zzz.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isOn ? .black : .white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 34, height: 26)
                    .background { pill(isOn) }
            }
            .help("Keep the display awake")
            Button { brain.tab = .mirror } label: {
                Image(systemName: "video.fill").font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 34, height: 26).background { pill(false) }
            }
            .help("Mirror")
        }
    }

    @ViewBuilder private var sound: some View {
        VStack(spacing: 6) {
            if let outputs = data.outputs, outputs.count > 1 { places(outputs).frame(height: 30).rise(0) }
            if let apps = data.apps {
                if apps.isEmpty { note("Nothing is making a sound").rise(0) }
                ForEach(Array(apps.prefix(IslandLayout.maximumRows).enumerated()), id: \.element.id) { index, app in
                    HStack(spacing: 10) {
                        Text(app.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            .frame(width: 100, alignment: .leading)
                        if app.status == .leftAlone {
                            Text("left alone to avoid call echo").font(.system(size: 11)).opacity(0.45)
                            Spacer()
                        } else {
                            RimSlider(value: app.volume, accent: accent) { perform(.setVolume(app.id, $0)) }
                            Text("\(Int((app.volume * 100).rounded()))%").font(.system(size: 11)).monospacedDigit()
                                .frame(width: 36, alignment: .trailing).opacity(app.status == .listening ? 0.4 : 0.8)
                        }
                    }
                    .frame(height: 26)
                    .rise(index)
                }
                if let trouble = data.mixerNote {
                    note(trouble)
                } else if apps.contains(where: { $0.status == .listening }) {
                    note("Waiting to hear it. Check System Audio Recording permission.")
                }
            } else {
                note("Set each app's volume on its own")
                chip("Turn on per-app volume") { perform(.enable(AudioRouter.id)) }.rise(1)
            }
        }
    }

    /// Where the sound goes.
    private func places(_ outputs: [SoundOutput]) -> some View {
        HStack(spacing: 6) {
            ForEach(outputs.prefix(3)) { output in
                Button { perform(.chooseOutput(output.id)) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: output.symbol)
                        Text(output.name).lineLimit(1).truncationMode(.tail)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(output.isCurrent ? .black : .white)
                    .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 26)
                    .background { pill(output.isCurrent) }
                }
                .help(output.isCurrent ? "Playing here" : "Play on \(output.name)")
            }
        }
    }

    private var shelf: some View {
        let files = data.files ?? []
        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(isTargeted ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(.white.opacity(0.22)))
                if data.isPrivate {
                    note("Hidden while you share")
                } else if files.isEmpty {
                    HStack(spacing: 10) {
                        Mascot(pet: stage.pet, mood: isTargeted ? .surprised : .awake, gaze: CGPoint(x: 0, y: 1),
                               size: stage.pet == .eyes ? 11 : 28)
                        Text(isTargeted ? "Yes please, drop it" : "Drag files here to park them")
                            .font(.system(size: 12, weight: .medium)).opacity(0.7)
                    }
                } else {
                    HStack(spacing: 8) {
                        ForEach(files.suffix(4)) { file in
                            VStack(spacing: 3) {
                                Image(systemName: "doc.fill").font(.system(size: 20)).foregroundStyle(accent.lead)
                                Text(file.url.lastPathComponent).font(.system(size: 10)).lineLimit(1)
                                    .truncationMode(.middle).frame(width: 96)
                            }
                            .modifier(DragsOut(url: file.url, reveal: { perform(.revealFile(file.id)) }) {
                                if data.emptiesShelf { perform(.removeFile(file.id)) }
                            })
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { perform(.revealFile(file.id)) }
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                        }
                    }
                }
            }
            .frame(height: 62)
            .scaleEffect(isTargeted ? 1.03 : 1)
            .animation(IslandMotion.pop, value: isTargeted)
            .animation(IslandMotion.pop, value: files)
            .rise(0)
            HStack {
                chip("Add files…") { perform(.addFiles) }
                if !files.isEmpty { chip("AirDrop…") { perform(.airDrop(files.map(\.id))) } }
                Spacer()
                if !files.isEmpty { chip("Clear") { files.forEach { perform(.removeFile($0.id)) } } }
            }
            .rise(1)
        }
    }

    @ViewBuilder private var clips: some View {
        VStack(spacing: 4) {
            if let items = data.clips {
                if data.isPrivate {
                    note("Hidden while you share")
                } else if items.isEmpty {
                    note("Copy something and it lands here").rise(0)
                }
                ForEach(Array(items.prefix(IslandLayout.maximumRows).enumerated()), id: \.element.id) { index, clip in
                    Button { perform(.copy(clip.id)) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: stage.copied == clip.id ? "checkmark.circle.fill"
                                  : clip.isPinned ? "pin.fill" : "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(stage.copied == clip.id || clip.isPinned ? accent.lead : .white.opacity(0.4))
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 14)
                            Text(clip.preview).font(.system(size: 12)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.07)))
                    }
                    .rise(index)
                }
            } else {
                note("Keep what you copy. Passwords are left out.")
                chip("Turn on Clipboard Vault") { perform(.enable(ClipboardVault.id)) }.rise(1)
            }
        }
    }

    // MARK: building blocks

    private func titles(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 13, weight: .semibold)).contentTransition(.opacity)
            if !detail.isEmpty { Text(detail).font(.system(size: 11)).opacity(0.55) }
        }
        .lineLimit(1)
    }

    private func ring(_ progress: Double, size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.02, min(1, progress)))
                .stroke(accent.gradient, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder private func pill(_ isOn: Bool) -> some View {
        if isOn { Capsule().fill(accent.gradient) } else { Capsule().fill(.white.opacity(0.1)) }
    }

    private func chip(_ title: String, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 12).frame(height: 26)
                .background(Capsule().fill(.white.opacity(0.1)))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).opacity(0.5).frame(maxWidth: .infinity, minHeight: 22)
    }
}

/// Left off for still pictures, like the drop target.
private struct DragsOut: ViewModifier {
    let url: URL
    let reveal: @MainActor () -> Void
    let landed: @MainActor () -> Void
    @Environment(\.islandIsStill) private var isStill

    func body(content: Content) -> some View {
        if isStill { content } else { content.overlay(ShelfDrag(url: url, click: reveal, landed: landed)) }
    }
}

/// Accepts files dragged onto the island. Left off for still pictures, which
/// cannot draw a drop target.
private struct FileDrop: ViewModifier {
    @Binding var isTargeted: Bool
    let receive: @MainActor (URL) -> Void
    @Environment(\.islandIsStill) private var isStill

    func body(content: Content) -> some View {
        if isStill {
            content
        } else {
            content.onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { Task { @MainActor in receive(url) } }
                    }
                }
                return true
            }
        }
    }
}
