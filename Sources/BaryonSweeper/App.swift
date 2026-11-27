import AppKit
import SwiftUI

@main
struct BaryonSweeperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = SweeperModel()

    var body: some Scene {
        Window("Baryon Sweeper", id: "main") {
            SweeperView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 540, height: 860)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Baryon Sweeper") { AppDelegate.showAbout() }
            }
            CommandGroup(replacing: .help) {
                Link("Wiring Diagram (pysweeper)", destination: URL(string: "https://github.com/khubik2/pysweeper#how-to")!)
                Link("Unbrick Guide (PSX-Place)", destination: URL(string:
                    "https://www.psx-place.com/threads/baryon-sweeper-r1-release-unbrick-1000-2000-and-3000-psp-consoles.32503/")!)
                Link("Unbrick Thread (PSPx.ru, Russian)", destination: URL(string: "https://www.pspx.ru/forum/showthread.php?p=1229948")!)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (swift run) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    static func showAbout() {
        let credits = """
        A native macOS port of pysweeper, the JigKick service battery emulator by khubik2.

        Baryon Sweeper is brought to you by M4j0r, Wildcard, Sean Shablack (Kyp40), Proxima, khubik, \
        dogecore, Mathieu Hervais, SSL/Zerotolerance, zecoxao, Yoti, ErikPshat, Boryan, lport3, dx3d \
        and the PSPx.ru JigKick thread, lolivera, 预见 (zakezzzz), dee008, Wr0zen, VrOdin and Davee.

        This tool is free. If you paid for it, demand a refund.
        """
        let attributed = NSAttributedString(string: credits, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: attributed])
        NSApp.activate(ignoringOtherApps: true)
    }
}
