// The way back to what you were doing: recent apps, AI tools, coding sessions.
import SwiftUI
import RimCore
import RimModules

struct JumpPage: View {
    let list: JumpList?
    let accent: AccentTheme
    let perform: @MainActor (PanelAction) -> Void

    var body: some View {
        if let list {
            VStack(alignment: .leading, spacing: 6) {
                row("Jump back in") {
                    ForEach(list.recent) { app in
                        tile(app.name, icon: app.bundleID) { perform(.jumpTo(app.bundleID)) }
                    }
                }
                .rise(0)
                row("Your AI") {
                    ForEach(list.tools) { tool in
                        tile(tool.name, icon: tool.bundleID, isRunning: tool.isRunning) {
                            if let bundleID = tool.bundleID {
                                perform(.jumpTo(bundleID))
                            } else if let web = tool.web {
                                perform(.openWeb(web))
                            }
                        }
                    }
                }
                .rise(1)
                ForEach(Array(list.sessions.prefix(3).enumerated()), id: \.element.id) { index, session in
                    line(session).rise(index + 2)
                }
            }
        } else {
            VStack(spacing: 6) {
                Text("Recent apps, your AI tools and coding sessions")
                    .font(.system(size: 11)).opacity(0.55).frame(minHeight: 22)
                Button { perform(.enable(JumpBack.id)) } label: {
                    Text("Turn on Jump Back In").font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Capsule().fill(.white.opacity(0.1)))
                }
                .rise(1)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func row(_ title: String, @ViewBuilder _ tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10, weight: .bold)).opacity(0.45)
            HStack(spacing: 4) { tiles() }
        }
        .frame(height: 63, alignment: .topLeading)
    }

    private func tile(_ name: String, icon bundleID: String?, isRunning: Bool = false,
                      action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                AppIcon(bundleID: bundleID, name: name, size: 32)
                    .overlay(alignment: .bottomTrailing) {
                        if isRunning {
                            Circle().fill(.green).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(.black, lineWidth: 1.5))
                        }
                    }
                Text(name).font(.system(size: 9, weight: .medium)).lineLimit(1).opacity(0.7)
            }
            .frame(width: 56)
            .contentShape(Rectangle())
        }
        .help(name)
    }

    private func line(_ session: CodingSession) -> some View {
        let tool = session.agent == .claude ? "com.anthropic.claudefordesktop" : "com.openai.codex"
        let name = session.agent == .claude ? "Claude" : "Codex"
        return HStack(spacing: 8) {
            Button { perform(.jumpTo(tool)) } label: {
                HStack(spacing: 8) {
                    AppIcon(bundleID: tool, name: name, size: 18)
                    Text(session.project).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text("\(name) · \(ago(session.updated))").font(.system(size: 10)).opacity(0.5)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .help("Open \(name)")
            if session.canResume {
                Button { perform(.resume(session)) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "terminal")
                        Text("Resume")
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8).frame(height: 19)
                    .background(Capsule().fill(accent.gradient))
                }
                .help("Resume in Terminal, in \(session.folder)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.07)))
    }

    private func ago(_ date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        switch seconds {
        case ..<90: return "just now"
        case ..<3600: return "\(Int(seconds / 60))m ago"
        case ..<86400: return "\(Int(seconds / 3600))h ago"
        default: return "\(Int(seconds / 86400))d ago"
        }
    }
}

/// An installed app's own icon; a lettered tile for one reached on the web.
struct AppIcon: View {
    let bundleID: String?
    let name: String
    let size: CGFloat

    var body: some View {
        if let icon = bundleID.flatMap(IconStore.shared.icon) {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(.white.opacity(0.14))
                .overlay(Text(name.prefix(2)).font(.system(size: size * 0.38, weight: .heavy, design: .rounded)))
                .frame(width: size * 0.82, height: size * 0.82)
                .frame(width: size, height: size)
        }
    }
}
