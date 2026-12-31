import SwiftUI
import RimCore
import RimModules

public enum PanelAction: Equatable {
    case toggle(ModuleID), grant(Permission), scene(RimScene), setVolume(String, Double)
    case snap(SnapZone), restoreWindow, startFocus(Int), endFocus, toggleKeepAwake
    case copy(UUID), pin(UUID), removeClip(UUID), removeFile(UUID), revealFile(UUID), addFiles
    case setAccent(AccentTheme), toggleCleansLinks, quit
    case enable(ModuleID), playback(PlayerCommand), dropFiles([URL]), openPanel
    case openSource, refreshPlayback
    case setPet(PetKind), setOutfit(Outfit), jumpTo(String), openWeb(URL), resume(CodingSession)
    case addTodo(String), toggleTodo(UUID), removeTodo(UUID), writeNote(String), join(URL)
    case chooseOutput(String), airDrop([UUID]), openSettings
}

/// The control panel, drawn entirely from `PanelData`.
public struct PanelView: View {
    public static let width: CGFloat = 360

    let data: PanelData
    let send: @MainActor (PanelAction) -> Void

    /// `opened` picks the first page of the dressing-up card, for pictures.
    public init(data: PanelData, opened: Int = 0, send: @escaping @MainActor (PanelAction) -> Void) {
        self.data = data
        self.send = send
        _wardrobe = State(initialValue: Wardrobe.allCases[opened % Wardrobe.allCases.count])
    }

    private enum Wardrobe: String, CaseIterable { case pets = "Friends", outfits = "Outfits", themes = "Themes" }
    @State private var wardrobe = Wardrobe.pets

    private var accent: AccentTheme { data.accent }
    private var look: ThemeLook { accent.look }
    private var ink: Color { look.ink }
    private var paper: LinearGradient { LinearGradient(colors: look.paper, startPoint: .top, endPoint: .bottom) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            landscape
            dressingUp
            if data.pet != .eyes { roaming }
            scenes
            if let track = data.nowPlaying { nowPlaying(track) }
            tiles
            if let apps = data.apps { sound(apps) }
            if data.canSnap { windows }
            if data.hasFocusTimer { focus }
            if let clips = data.clips { clipboard(clips) }
            if let files = data.files { shelf(files) }
            features
        }
        .padding(12)
        .frame(width: Self.width)
        .background(paper)
        .foregroundStyle(ink)
        .fontDesign(.rounded)
        .buttonStyle(SquishButtonStyle())
        .environment(\.ink, ink)
        .environment(\.petDress, PetDress(outfit: data.outfit, tint: accent))
        .environment(\.colorScheme, look.isLight ? .light : .dark)
    }

    // MARK: pieces

    /// The theme's landscape, with whoever lives here standing in it.
    private var landscape: some View {
        let isDark = !look.isLight
        return ZStack(alignment: .topLeading) {
            Diorama(theme: accent)
            Group {
                if data.pet == .eyes {
                    // White eyes need the dark of the notch round them.
                    Mascot(pet: .eyes, mood: .happy, size: 22)
                        .padding(.horizontal, 20).padding(.vertical, 9)
                        .background(Capsule().fill(.black)).padding(.bottom, 24)
                } else if data.petRoams {
                    Label("\(data.pet.name) is out playing", systemImage: "pawprint.fill")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(Capsule().fill(.white.opacity(isDark ? 0.16 : 0.7)))
                        .padding(.bottom, 20)
                } else {
                    PetStand(pet: data.pet).help("Click \(data.pet.name)")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text("Happy \(weekday)!").font(.system(size: 17, weight: .heavy))
                Text(underGreeting)
                    .font(.system(size: 11, weight: .semibold)).opacity(0.75)
            }
            .shadow(color: isDark ? .black.opacity(0.35) : .white.opacity(0.8), radius: 4)
            .padding(12)
            corner("gearshape.fill", "Settings", isDark) { send(.openSettings) }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
        }
        .frame(height: 158)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func corner(_ symbol: String, _ help: String, _ isDark: Bool,
                        _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .frame(width: 24, height: 24).background(Circle().fill(.white.opacity(isDark ? 0.14 : 0.6)))
        }
        .help(help)
    }

    private var underGreeting: String {
        if data.pet == .eyes { return "Boop is watching over things" }
        guard data.bond.points > 0 else { return "\(data.pet.name) says \(data.pet.sound.lowercased())" }
        return data.bond.level.title + (data.bond.streak > 1 ? " · \(data.bond.streak) days together" : "")
    }

    private var weekday: String { Date().formatted(.dateTime.weekday(.wide)) }

    /// Friends, outfits and themes, one at a time so the panel stays short.
    private var dressingUp: some View {
        card {
            VStack(spacing: 9) {
                HStack(spacing: 4) {
                    ForEach(Wardrobe.allCases, id: \.self) { page in
                        let isOn = wardrobe == page
                        Button { wardrobe = page } label: {
                            Text(page.rawValue).font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(isOn ? accent.onAccent : ink.opacity(0.65))
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background { if isOn { Capsule().fill(accent.gradient) } }
                                .contentShape(Capsule())
                        }
                    }
                }
                .padding(3)
                .background(Capsule().fill(ink.opacity(0.07)))
                Group {
                    switch wardrobe {
                    case .pets:
                        grid(PetKind.allCases, columns: 4) { pet in
                            choice(pet.title, isOn: data.pet == pet) { send(.setPet(pet)) } picture: {
                                Mascot(pet: pet, mood: data.pet == pet ? .happy : .awake, size: pet == .eyes ? 9 : 27)
                                    .padding(.horizontal, pet == .eyes ? 9 : 0).padding(.vertical, pet == .eyes ? 5 : 0)
                                    .background { if pet == .eyes { Capsule().fill(.black) } }
                            }
                        }
                    case .outfits:
                        grid(Outfit.allCases, columns: 4) { outfit in
                            choice(outfit.title, isOn: data.outfit == outfit) { send(.setOutfit(outfit)) } picture: {
                                Mascot(pet: data.pet == .eyes ? .cat : data.pet, mood: data.outfit == outfit ? .happy : .awake, size: 25)
                                    .environment(\.petDress, PetDress(outfit: outfit, tint: accent))
                                    .offset(y: 3)
                            }
                        }
                    case .themes:
                        grid(AccentTheme.allCases, columns: 5) { theme in
                            choice(theme.title, isOn: theme == accent) { send(.setAccent(theme)) } picture: {
                                swatch(theme)
                            }
                        }
                    }
                }
                .frame(height: 134, alignment: .top)
            }
        }
    }

    private func grid<Item: Hashable, Cell: View>(_ items: [Item], columns: Int,
                                                  @ViewBuilder cell: @escaping (Item) -> Cell) -> some View {
        VStack(spacing: 6) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(items[start..<min(start + columns, items.count)], id: \.self) { cell($0) }
                }
            }
        }
    }

    private func choice<Picture: View>(_ title: String, isOn: Bool, choose: @escaping @MainActor () -> Void,
                                       @ViewBuilder picture: () -> Picture) -> some View {
        Button(action: choose) {
            VStack(spacing: 3) {
                picture().frame(height: 38)
                Text(title).font(.system(size: 9.5, weight: .bold)).opacity(isOn ? 1 : 0.6).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 5).padding(.bottom, 6)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ink.opacity(isOn ? 0.1 : 0.045)))
            .overlay {
                if isOn { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.gradient, lineWidth: 2) }
            }
            .contentShape(Rectangle())
        }
    }

    /// A theme in miniature: its sky, its hill and what drifts there.
    private func swatch(_ theme: AccentTheme) -> some View {
        let look = theme.look, size = DriftArt.size(look.drift)
        return ZStack {
            LinearGradient(colors: look.sky, startPoint: .top, endPoint: .bottom)
            Diorama.Hill(peak: 0.65, height: 0.42).fill(look.hills[0])
            Diorama.Hill(peak: 0.25, height: 0.26).fill(look.hills[1])
            if let colour = DriftArt.colours(theme).first {
                let scale = min(1.3, 15 / size.width)
                Path(DriftArt.path(look.drift, in: CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))))
                    .fill(colour).frame(width: size.width * scale, height: size.height * scale).offset(y: -5)
            }
        }
        .frame(width: 50, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var scenes: some View {
        HStack(spacing: 8) {
            ForEach(RimScene.all) { scene in
                let active = data.scene == scene
                Button { send(.scene(scene)) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: scene.symbol)
                        Text(scene.title)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(active ? accent.onAccent : ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if active { Capsule().fill(accent.gradient) } else { Capsule().fill(ink.opacity(0.08)) }
                    }
                }
            }
        }
    }

    private var roaming: some View {
        HStack(spacing: 8) {
            Label("Let \(data.pet.name) roam and play", systemImage: "pawprint.fill")
                .font(.system(size: 12, weight: .medium))
            Spacer(minLength: 0)
            RimSwitch(isOn: data.petRoams, accent: accent) { send(.toggle(PetCompanion.id)) }
        }
    }

    private func nowPlaying(_ track: NowPlaying) -> some View {
        let tint = ArtCache.tint(track, accent: accent)
        return card {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button { send(.openSource) } label: { ArtTile(track: track, accent: accent, size: 40) }
                        .help("Open \(track.source)")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.system(size: 13, weight: .semibold))
                        Text(track.artist).font(.system(size: 11)).opacity(0.6)
                    }.lineLimit(1)
                    Spacer()
                    Button { send(.playback(.previous)) } label: { Image(systemName: "backward.fill") }
                    Button { send(.playback(.playPause)) } label: {
                        Image(systemName: track.isPlaying ? "pause.fill" : "play.fill").frame(width: 20)
                    }
                    Button { send(.playback(.next)) } label: { Image(systemName: "forward.fill") }
                }
                if track.duration != nil, track.position != nil {
                    Scrubber(track: track, tint: tint, canSeek: data.canControlPlayer) { send(.playback(.seek($0))) }
                        .frame(height: 14)
                }
            }
        }
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            if let cpu = data.cpu {
                tile("\(Int((cpu * 100).rounded()))%", "Processor") { gauge("cpu", cpu) }
            }
            if let battery = data.battery {
                tile("\(Int((battery.level * 100).rounded()))%",
                     battery.isCharging ? "Charging" : battery.onPower ? "Plugged in" : "Battery") {
                    gauge(battery.isCharging ? "bolt.fill" : "battery.75percent", battery.level)
                }
            }
            Button { send(.toggleKeepAwake) } label: {
                let isOn = data.keepingAwake == true
                tile(isOn ? "Awake" : "Normal", "Display") {
                    Image(systemName: isOn ? "eye.fill" : "moon.zzz.fill").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOn ? accent.onAccent : ink.opacity(0.7))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(isOn ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(ink.opacity(0.1))))
                }
            }
            .help("Keep the display awake")
        }
    }

    private func tile<Picture: View>(_ value: String, _ caption: String, @ViewBuilder picture: () -> Picture) -> some View {
        HStack(spacing: 7) {
            picture()
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 14, weight: .bold)).monospacedDigit()
                Text(caption).font(.system(size: 9.5, weight: .medium)).opacity(0.55)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
    }

    private func gauge(_ symbol: String, _ level: Double) -> some View {
        ZStack {
            Circle().stroke(ink.opacity(0.12), lineWidth: 3.5)
            Circle().trim(from: 0, to: min(1, max(0.02, level)))
                .stroke(accent.gradient, style: StrokeStyle(lineWidth: 3.5, lineCap: .round)).rotationEffect(.degrees(-90))
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).opacity(0.85)
        }
        .padding(1.75)
        .frame(width: 32, height: 32)
    }

    private func sound(_ apps: [AudioApp]) -> some View {
        card("Sound") {
            if apps.isEmpty { hint("Nothing is playing") }
            ForEach(apps) { app in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 10) {
                        Text(app.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            .frame(width: 92, alignment: .leading)
                        if app.status == .leftAlone {
                            Text("Left alone, to avoid call echo").font(.system(size: 11)).opacity(0.5)
                            Spacer()
                        } else {
                            RimSlider(value: app.volume, accent: accent) { send(.setVolume(app.id, $0)) }
                            Text("\(Int((app.volume * 100).rounded()))%").font(.system(size: 11)).monospacedDigit()
                                .frame(width: 36, alignment: .trailing).opacity(0.75)
                        }
                    }
                    if app.status == .listening {
                        hint("Waiting to hear it. If this stays, allow Boopnook under Privacy & Security › System Audio Recording.")
                    }
                }
            }
            if let note = data.mixerNote { warning(note) }
        }
    }

    private var windows: some View {
        card("Windows") {
            VStack(spacing: 6) {
                zoneRow([.leftHalf, .rightHalf, .leftThird, .middleThird, .rightThird, .maximize])
                HStack(spacing: 6) {
                    ForEach([SnapZone.topLeft, .topRight, .bottomLeft, .bottomRight, .center], id: \.self, content: zone)
                    Button { send(.restoreWindow) } label: {
                        Image(systemName: "arrow.uturn.backward").frame(maxWidth: .infinity, minHeight: 30)
                            .background(RoundedRectangle(cornerRadius: 8).fill(ink.opacity(0.07)))
                    }.opacity(data.canRestore ? 1 : 0.35).help("Put the window back")
                }
            }
        }
    }

    private func zoneRow(_ zones: [SnapZone]) -> some View {
        HStack(spacing: 6) { ForEach(zones, id: \.self, content: zone) }
    }

    private func zone(_ zone: SnapZone) -> some View {
        Button { send(.snap(zone)) } label: {
            let size = CGSize(width: 26, height: 17)
            let unit = zone.unitRect
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).stroke(ink.opacity(0.35), lineWidth: 1)
                RoundedRectangle(cornerRadius: 2).fill(accent.gradient)
                    .frame(width: unit.width * size.width - 2, height: unit.height * size.height - 2)
                    .offset(x: unit.minX * size.width + 1, y: (1 - unit.maxY) * size.height + 1)
            }
            .frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(ink.opacity(0.07)))
        }.help(zone.title)
    }

    private var focus: some View {
        card("Focus") {
            HStack(spacing: 8) {
                if let title = data.focus {
                    Text(title).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    Spacer()
                    chip("End") { send(.endFocus) }
                } else {
                    ForEach([5, 25, 50], id: \.self) { minutes in
                        chip("\(minutes) min") { send(.startFocus(minutes)) }
                    }
                    Spacer()
                }
            }
        }
    }

    private func clipboard(_ clips: [PanelData.Clip]) -> some View {
        card("Clipboard · \(ClipboardVault.historyChord)") {
            if data.isPrivate {
                hint("Hidden while your screen is shared")
            } else if clips.isEmpty {
                hint("Copy something and it shows up here. Passwords are left out.")
            }
            ForEach(clips) { clip in
                HStack(spacing: 8) {
                    Button { send(.copy(clip.id)) } label: {
                        Text(clip.preview).font(.system(size: 12)).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.help("Copy again")
                    Button { send(.pin(clip.id)) } label: {
                        Image(systemName: clip.isPinned ? "pin.fill" : "pin")
                            .foregroundStyle(clip.isPinned ? accent.lead : ink.opacity(0.45))
                    }
                    Button { send(.removeClip(clip.id)) } label: { Image(systemName: "xmark").opacity(0.45) }
                }.font(.system(size: 11))
            }
        }
    }

    private func shelf(_ files: [PanelData.File]) -> some View {
        card("Shelf") {
            if data.isPrivate {
                hint("Hidden while your screen is shared")
            } else if files.isEmpty {
                hint("Drop files on the menu bar icon to park them here")
            }
            ForEach(files) { file in
                HStack(spacing: 8) {
                    Image(systemName: "doc.fill").foregroundStyle(accent.lead)
                    Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { send(.revealFile(file.id)) } label: { Image(systemName: "magnifyingglass").opacity(0.6) }
                    Button { send(.removeFile(file.id)) } label: { Image(systemName: "xmark").opacity(0.45) }
                }
                .font(.system(size: 12))
                .onDrag { NSItemProvider(object: file.url as NSURL) }
            }
            HStack(spacing: 8) {
                chip("Add files…") { send(.addFiles) }
                Spacer()
            }
        }
    }

    /// Every switch is in Settings. Here are only the ones that need a hand.
    private var features: some View {
        let stuck = data.features.filter { $0.note != nil }
        return VStack(spacing: 10) {
            if !stuck.isEmpty {
                card("Needs a hand") {
                    ForEach(stuck) { feature in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(feature.title).font(.system(size: 12, weight: .medium))
                                if let note = feature.note { warning(note) }
                            }
                            Spacer()
                            ForEach(feature.needs, id: \.self) { permission in
                                chip("Allow…") { send(.grant(permission)) }
                            }
                            RimSwitch(isOn: feature.isOn, accent: accent) { send(.toggle(feature.id)) }
                        }
                    }
                }
            }
            // Quitting is down here, away from anything pressed often.
            HStack(spacing: 8) {
                Button { send(.openSettings) } label: {
                    HStack {
                        Image(systemName: "gearshape.fill").foregroundStyle(accent.lead)
                        Text("Settings and all features")
                        Spacer()
                        Image(systemName: "chevron.right").opacity(0.4)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                    .contentShape(Rectangle())
                }
                Button { send(.quit) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "power").opacity(0.6)
                        Text("Quit")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
                    .contentShape(Rectangle())
                }
                .help("Quit Boopnook")
            }
        }
    }

    // MARK: building blocks

    private func card<Content: View>(_ title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased()).font(.system(size: 10, weight: .bold)).kerning(1.2).opacity(0.45)
            }
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
    }

    private var cardFill: Color { .white.opacity(look.isLight ? 0.72 : 0.06) }

    private func chip(_ title: String, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(Capsule().fill(ink.opacity(0.1)))
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).opacity(0.5).fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.system(size: 10)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

/// 0 to 200%, with a notch at 100% that the knob settles into.
struct RimSlider: View {
    let value: Double
    let accent: AccentTheme
    let change: @MainActor (Double) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let position = width * min(1, max(0, value / 2))
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.14)).frame(height: 5)
                Capsule().fill(accent.gradient).frame(width: position, height: 5)
                Rectangle().fill(ink.opacity(0.45)).frame(width: 1.5, height: 11).offset(x: width / 2 - 0.75)
                Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5).frame(width: 12, height: 12).offset(x: min(width - 12, max(0, position - 6)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let raw = min(2, max(0, drag.location.x / width * 2))
                change(abs(raw - 1) < 0.06 ? 1 : raw)
            })
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            change(min(2, max(0, value + (direction == .increment ? 0.1 : -0.1))))
        }
    }
}

struct RimSwitch: View {
    let isOn: Bool
    let accent: AccentTheme
    let toggle: @MainActor () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        Button(action: toggle) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                if isOn { Capsule().fill(accent.gradient) } else { Capsule().fill(ink.opacity(0.16)) }
                Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).padding(2.5)
            }
            .frame(width: 34, height: 19)
        }
        .accessibilityValue(isOn ? "On" : "Off")
    }
}
