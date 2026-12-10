// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import Testing
@testable import LeanFeatures

@MainActor
@Suite("Report a problem window")
struct ReportProblemWindowTests {
    /// Regression: without a minimum width, wrapped text was measured at a sliver of width and the
    /// window's minimum height grew past 3000 points.
    @Test func windowFitsOnALaptopScreen() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: ReportProblemView.idealWidth, height: 520),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: ReportProblemView(reporter: .shared) {}.jTextSizeRoot())
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width <= 600)
        #expect(host.fittingSize.height <= 700)
        #expect(window.contentMinSize.width >= ReportProblemView.minWidth)
        #expect(window.contentMinSize.height <= 700)
        #expect(window.frame.height <= 760)
    }
}
