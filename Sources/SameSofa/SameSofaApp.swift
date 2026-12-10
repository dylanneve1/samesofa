import AppKit
import SwiftUI

@main
struct SameSofaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("SameSofa", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.pairing.controller)
                .environmentObject(model.stats)
                .preferredColorScheme(.dark)
                .frame(minWidth: 820, minHeight: 520)
                .modifier(LaunchWindowOpener())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                // On the first screen: host this film. In a room (host): watch this film instead; the call goes on.
                Button("Open…") { model.chooseFilm() }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(!model.canChooseFilm)
                Button("Add to Up Next…") { model.addToQueue() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(!model.canQueue)
                Button("Close Film") { model.closeFilm() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(!model.canCloseFilm)
            }
            CommandGroup(replacing: .appInfo) { InfoMenuItems() }
            CommandGroup(replacing: .help) { ShortcutsMenuItem() }
            CommandGroup(before: .windowList) { OurSofaMenuItem(); Divider() }
        }

        Window("Our Sofa", id: "sofa") {
            OurSofaView()
                .environmentObject(model.stats)
                .environmentObject(model.settings)
                .environmentObject(model.pairing.controller)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 860, height: 820)

        Window("About SameSofa", id: "about") {
            AboutView().preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)

        Window("Acknowledgements", id: "acknowledgements") {
            AcknowledgementsView().preferredColorScheme(.dark)
        }
        .defaultSize(width: 680, height: 720)

        Window("Keyboard Shortcuts", id: "shortcuts") {
            ShortcutsView().preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environmentObject(model.settings)
                .environmentObject(model.stats)
                .environmentObject(model.pairing.controller)
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        // Started from a terminal (tests, screenshots): still behave like a normal app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // The winter Dock icon, when the seasonal theme is on today.
        _ = Seasonal.shared
        #if DEBUG
        if let job = LaunchOptions.shared.renderDockIcon?.split(separator: ","), job.count == 2,
           let base = NSImage(contentsOfFile: String(job[0])) {
            let icon = FestiveDockIcon.make(from: base)
            if let tiff = icon.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: String(job[1])))
            }
            exit(0)
        }
        if let job = LaunchOptions.shared.renderDockIcon, !job.contains(",") {
            // Tests: save the icon the app has set for its Dock tile (a moment after launch).
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let tiff = NSApp.applicationIconImage.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: job))
                }
            }
        }
        #endif
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var stats: StatsModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            // The call's screens draw their own (PartyView).
            SeasonalBackdrop(kind: model.screen == .party ? .plain : .lobby).ignoresSafeArea()
            switch model.screen {
            case .welcome:
                WelcomeView().transition(.opacity)
            case .join:
                JoinView().transition(.opacity)
            case .party:
                if let party = model.party {
                    PartyView(party: party, playback: party.playback).transition(.opacity)
                }
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            if Theme.festive, model.screen != .party {
                FairyLights().ignoresSafeArea().transition(.opacity)
            }
        }
        .overlay { PairingOverlay() }
        .overlay {
            // The report on the call that just ended, until it is dismissed (it stays in "Our sofa").
            if model.screen == .welcome, let report = stats.lastReport {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea()
                        .onTapGesture { withAnimation { stats.lastReport = nil } }
                        .accessibilityHidden(true)
                    GeometryReader { geo in
                        // Centred; scrolls if the window is too short for it.
                        ScrollView {
                            SessionReportCard(record: report, summarizing: stats.summarizing.contains(report.id),
                                              dismiss: { withAnimation { stats.lastReport = nil } },
                                              openSofa: { stats.lastReport = nil; openWindow(id: "sofa") })
                                .padding(.vertical, 30)
                                .frame(maxWidth: .infinity, minHeight: geo.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.spring(duration: 0.4), value: stats.lastReport?.id)
        .animation(.easeInOut(duration: 0.25), value: model.screen)
        .sheet(isPresented: firstLaunchNotice) { FirstLaunchNotice { noticeSeen = true } }
    }

    /// Shown once, on the first launch (never in test or screenshot runs).
    @AppStorage("firstLaunchNoticeSeen") private var noticeSeen = false
    private var firstLaunchNotice: Binding<Bool> {
        Binding(get: { !noticeSeen && !LaunchOptions.shared.isScripted }, set: { if !$0 { noticeSeen = true } })
    }
}

extension LaunchOptions {
    /// Started by a script or test (command-line switches), not by a person.
    var isScripted: Bool {
        server != nil || hostFilm != nil || joinCode != nil || synthetic || screen != nil || typeTest != nil || show != nil || testConnectionOutput != nil
            || room || !script.isEmpty
    }
}

struct FirstLaunchNotice: View {
    let done: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "sofa.fill").font(.system(size: 34)).foregroundStyle(Theme.accent)
            Text("Welcome to SameSofa").font(.title2.weight(.semibold))
            Text("SameSofa is free, open-source software provided as is, with no warranty. Only share films you have the right to share.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            Button(action: done) { Text("OK").frame(width: 90) }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
        }
        .padding(30)
        .frame(width: 400)
    }
}

/// SameSofa ▸ About SameSofa, Acknowledgements…
struct InfoMenuItems: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("About SameSofa") { openWindow(id: "about") }
        Button("Acknowledgements…") { openWindow(id: "acknowledgements") }
    }
}

/// Help ▸ Keyboard Shortcuts
struct ShortcutsMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Keyboard Shortcuts") { openWindow(id: "shortcuts") }
    }
}

/// Screenshots only (`--show about` and the like): opens a window without a click.
struct LaunchWindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    func body(content: Content) -> some View {
        content.onAppear {
            if let size = LaunchOptions.shared.windowSize {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    NSApp.windows.first { $0.title == "SameSofa" && $0.isVisible }?.setContentSize(size)
                }
            }
            switch LaunchOptions.shared.show {
            case "about": openWindow(id: "about")
            case "acknowledgements": openWindow(id: "acknowledgements")
            case "shortcuts": openWindow(id: "shortcuts")
            case "sofa", "sofa-bottom", "sofa-diary": openWindow(id: "sofa")
            case "settings", "settings-sofa", "settings-appearance", "settings-sounds", "settings-ai": openSettings()
            default: break
            }
        }
    }
}

enum Theme {
    static let background = Color(red: 0.05, green: 0.05, blue: 0.07)
    static let card = Color.white.opacity(0.06)
    static let cardBorder = Color.white.opacity(0.09)
    /// Warm lamp-light orange; candle gold while the seasonal theme is on (SeasonalViews.swift).
    static var accent: Color { festive ? gold : lampAccent }
    static let secondaryText = Color.white.opacity(0.6)
}
