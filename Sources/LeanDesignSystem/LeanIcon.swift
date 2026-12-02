// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// LeanMac feature marks. Native symbols still handle platform conventions such as
/// keyboard legends, disclosure arrows, and menu checkmarks.
package struct LeanIcon: View {
    private let name: String
    private let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    package init(_ name: String, size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    package var body: some View {
        if let mark = LeanMark(name: name) {
            Canvas { context, size in
                var context = context
                context.scaleBy(x: size.width / 24, y: size.height / 24)
                mark.draw(in: context, dark: scheme == .dark)
            }
            .frame(width: size, height: size)
        } else {
            Image(systemName: name).font(.system(size: size))
        }
    }
}

package struct LeanIconLabel: View {
    private let title: String
    private let icon: String
    private let size: CGFloat

    package init(_ title: String, icon: String, size: CGFloat = 15) {
        self.title = title
        self.icon = icon
        self.size = size
    }

    package var body: some View {
        Label {
            Text(title)
        } icon: {
            LeanIcon(icon, size: size).accessibilityHidden(true)
        }
    }
}

private enum LeanMark {
    case overview, processor, tools, cleaner, battery, charging, memory
    case screen, laptop, windows, split, camera, capture, storage, trash, folder, document, searchFile
    case lock, shield, alertShield, heat, fan, network, awake, wind, scissors, keyboard, settings
    case moon, alert, calendar, globe, power, kit, record, package, update, info
    case gpu, bluetooth, sun, hand, warning, lightning, pen, marker, text, pixels, redact, copy, save

    init?(name: String) {
        switch name {
        case "gauge.with.dots.needle.67percent", "waveform.path.ecg": self = .overview
        case "cpu": self = .processor
        case "wrench.and.screwdriver", "hammer": self = .tools
        case "sparkles": self = .cleaner
        case "battery.75percent", "battery.100": self = .battery
        case "battery.100.bolt", "bolt.batteryblock.fill": self = .charging
        case "memorychip": self = .memory
        case "display", "display.trianglebadge.exclamationmark": self = .screen
        case "leanmac.graphics": self = .gpu
        case "laptopcomputer": self = .laptop
        case "macwindow.on.rectangle": self = .windows
        case "rectangle.split.2x1": self = .split
        case "camera.viewfinder": self = .camera
        case "viewfinder": self = .capture
        case "internaldrive": self = .storage
        case "trash": self = .trash
        case "folder": self = .folder
        case "doc.text": self = .document
        case "doc.text.magnifyingglass": self = .searchFile
        case "lock": self = .lock
        case "checkmark.shield", "checkmark.seal": self = .shield
        case "exclamationmark.shield": self = .alertShield
        case "thermometer.high", "thermometer.medium", "thermometer.sun": self = .heat
        case "fan": self = .fan
        case "arrow.up.arrow.down": self = .network
        case "cup.and.saucer": self = .awake
        case "wind": self = .wind
        case "scissors": self = .scissors
        case "keyboard", "keyboard.badge.ellipsis": self = .keyboard
        case "slider.horizontal.3", "gearshape": self = .settings
        case "moon.stars": self = .moon
        case "wave.3.right", "wave.3.forward.circle.fill": self = .bluetooth
        case "bell.badge": self = .alert
        case "calendar.badge.exclamationmark", "calendar.badge.clock": self = .calendar
        case "globe": self = .globe
        case "power", "power.circle": self = .power
        case "app.dashed": self = .kit
        case "record.circle": self = .record
        case "shippingbox.fill": self = .package
        case "arrow.down.circle", "clock.arrow.circlepath": self = .update
        case "info.circle": self = .info
        case "sun.max.fill", "sun.max", "sun.min": self = .sun
        case "hand.raised.fill": self = .hand
        case "exclamationmark.triangle", "exclamationmark.triangle.fill": self = .warning
        case "bolt", "bolt.fill": self = .lightning
        case "pencil.tip": self = .pen
        case "highlighter": self = .marker
        case "textformat": self = .text
        case "square.grid.3x3.fill": self = .pixels
        case "rectangle.fill": self = .redact
        case "doc.on.doc.fill": self = .copy
        case "arrow.down.to.line.compact": self = .save
        default: return nil
        }
    }

    private var colors: (lightInk: UInt32, lightFill: UInt32, darkInk: UInt32, darkFill: UInt32) {
        switch self {
        case .processor, .battery, .charging, .memory, .screen, .laptop, .fan, .network, .heat, .gpu, .bluetooth:
            return (0x216865, 0xd0ede7, 0x95ddd5, 0x315d5f)
        case .cleaner, .storage, .trash, .folder, .document, .searchFile, .package, .warning, .alertShield, .sun:
            return (0x925027, 0xffe3cc, 0xffc08f, 0x6c4b3b)
        case .overview, .shield, .info, .update, .globe:
            return (0x365798, 0xcbdcff, 0xa3bcff, 0x344c7f)
        default:
            return (0x674493, 0xe7dafa, 0xd0b5ff, 0x554479)
        }
    }

    fileprivate func draw(in context: GraphicsContext, dark: Bool) {
        let palette = colors
        let ink = Color(iconRGB: dark ? palette.darkInk : palette.lightInk)
        let fill = Color(iconRGB: dark ? palette.darkFill : palette.lightFill)

        typealias Vertex = (CGFloat, CGFloat)
        func path(_ vertices: [Vertex], close: Bool = false) -> Path {
            var path = Path()
            guard let first = vertices.first else { return path }
            path.move(to: CGPoint(x: first.0, y: first.1))
            for (x, y) in vertices.dropFirst() { path.addLine(to: CGPoint(x: x, y: y)) }
            if close { path.closeSubpath() }
            return path
        }
        func line(_ vertices: [Vertex], width: CGFloat = 1.5) {
            context.stroke(path(vertices), with: .color(ink),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        func face(_ vertices: [Vertex], solid: Bool = false) {
            let border = path(vertices, close: true)
            context.fill(border, with: .color(solid ? ink : fill))
            if !solid {
                context.stroke(border, with: .color(ink),
                               style: StrokeStyle(lineWidth: 1.45, lineJoin: .round))
            }
        }
        func tile(_ x: CGFloat, _ y: CGFloat, _ right: CGFloat, _ bottom: CGFloat, cut: CGFloat = 2.4) {
            face([(x, y + cut), (x + cut, y), (right, y), (right, bottom - cut),
                  (right - cut, bottom), (x, bottom)])
        }
        func dot(_ x: CGFloat, _ y: CGFloat, radius: CGFloat = 1) {
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius,
                                                width: 2 * radius, height: 2 * radius)), with: .color(ink))
        }
        func ring(_ x: CGFloat, _ y: CGFloat, radius: CGFloat) {
            let circle = Path(ellipseIn: CGRect(x: x - radius, y: y - radius,
                                                width: 2 * radius, height: 2 * radius))
            context.fill(circle, with: .color(fill))
            context.stroke(circle, with: .color(ink), lineWidth: 1.45)
        }

        switch self {
        case .overview:
            face([(3.5,19.5),(3.5,10.7),(7.1,6.6),(10.9,4.1),(20.7,4.1),(20.7,16.1),(17,19.5)])
            line([(6.3,15.6),(8.8,12.6),(11.7,14.1),(15.6,9.2),(17.7,9.2)], width: 1.7)
            dot(17.7,9.2, radius: 1.15)
        case .processor:
            for pin: CGFloat in [8,12,16] {
                line([(pin,2.8),(pin,5.1)]); line([(pin,18.9),(pin,21.2)])
                line([(2.8,pin),(5.1,pin)]); line([(18.9,pin),(21.2,pin)])
            }
            tile(5, 5, 19, 19, cut: 2.5)
            face([(8.7,10.3),(10.3,8.7),(15.3,8.7),(15.3,13.7),(13.7,15.3),(8.7,15.3)], solid: true)
        case .tools:
            face([(7.2,4.1),(10.4,3.4),(10.3,4.9),(7.4,7.1),(8.1,10),(11,10.6),(13.6,8.2),
                  (15.1,8.5),(14.4,11.9),(13,13.6),(10.5,14.3),(7.3,20.2),(5.3,21.1),(3.5,19.5),
                  (3.9,17.4),(7.2,12.4),(5.3,10.4),(4.9,7.7),(5.6,5.6)])
            dot(6,18.3, radius: 0.78)
            line([(16.1,15.3),(20.5,19.7)], width: 2.5); line([(17.5,16.7),(20.3,13.9)])
        case .cleaner:
            face([(3.2,14.9),(7.1,14.9),(8.6,16.8),(14.3,16.8),(15.9,14.9),(21,14.9),(19.3,20.7),(5.3,20.7)])
            line([(7,19),(16.8,19)], width: 1.2)
            line([(13.1,8),(18.1,3.4)], width: 2.1)
            face([(11.7,6.7),(15.2,9.5),(12.5,13),(7.6,13),(8.6,10.6),(10.1,9.8)])
            line([(3.1,7.8),(6.6,7.8)], width: 1.3); dot(4.6,11.2, radius: 0.95)
        case .battery, .charging:
            face([(3,9.2),(5.1,6.8),(19,6.8),(19,14.9),(16.9,17.2),(3,17.2)])
            line([(21.5,10.1),(21.5,13.9)], width: 1.75)
            if self == .charging {
                face([(11.8,8.4),(8,12.7),(11,12.7),(10.4,15.8),(15,11),(12.1,11)], solid: true)
            } else {
                face([(6,10.4),(7.6,9.2),(11,9.2),(11,13.7),(9.5,14.8),(6,14.8)], solid: true)
                face([(12.7,10.4),(14.2,9.2),(16.3,9.2),(16.3,13.7),(14.8,14.8),(12.7,14.8)], solid: true)
            }
        case .memory:
            tile(2.7, 5.5, 21.3, 17, cut: 2.5)
            for pin: CGFloat in [5.8,9.3,14.4,17.9] { line([(pin,17.4),(pin,20)]) }
            face([(5.9,10.4),(7.1,9.2),(10.7,9.2),(10.7,13.4),(5.9,13.4)], solid: true)
            face([(12.8,10.4),(14,9.2),(17.6,9.2),(17.6,13.4),(12.8,13.4)], solid: true)
        case .screen, .laptop, .windows, .split, .kit:
            if self == .windows { tile(7, 3.5, 21, 16) }
            tile(3.5, self == .windows ? 7 : 4.5, self == .windows ? 17 : 20.5, 16.5)
            if self == .screen { line([(12,16.6),(12,19.5)]); line([(8,19.5),(16,19.5)]) }
            if self == .laptop { line([(2.5,19.5),(21.5,19.5)], width: 2) }
            if self == .split { line([(12,5),(12,16)]) }
            if self == .kit { line([(9,11),(15,11)]); line([(12,8),(12,14)]) }
        case .camera, .capture:
            line([(4,8),(4,4),(8,4)]); line([(16,4),(20,4),(20,8)])
            line([(4,16),(4,20),(8,20)]); line([(16,20),(20,20),(20,16)])
            if self == .camera { ring(12,12, radius: 3.8); dot(12,12, radius: 1.15) }
            else { line([(9,12),(15,12)]); line([(12,9),(12,15)]) }
        case .storage:
            face([(3,13),(6,6.5),(18,6.5),(21,13),(21,18),(3,18)])
            line([(3.4,13),(20.6,13)]); dot(17.6,15.5)
        case .trash:
            face([(6,7),(18,7),(16.5,20.5),(7.5,20.5)])
            line([(4,7),(20,7)]); line([(9,6.5),(9,4),(15,4),(15,6.5)])
            line([(10,10),(10.5,17)]); line([(14,10),(13.5,17)])
        case .folder:
            face([(3.3,7),(6,4.5),(10,4.5),(12.4,7),(20.8,7),(20.8,17),(18.8,19.5),(3.3,19.5)])
            line([(3.4,10.6),(20.6,10.6)])
        case .document, .searchFile:
            face([(5,5.7),(7.4,3.3),(14.5,3.3),(19,8),(19,19),(16.8,21),(5,21)])
            line([(14.5,3.5),(14.5,8),(18.8,8)])
            line([(8.5,11.5),(15.5,11.5)]); line([(8.5,15),(13,15)])
            if self == .searchFile { ring(16.7,16.9, radius: 3.1); line([(19,19),(21,21)]) }
        case .lock:
            line([(8,11),(8,7),(10,4.5),(14,4.5),(16,7),(16,11)])
            tile(5.5, 10, 18.5, 20, cut: 2)
            line([(12,13.4),(12,16.7)], width: 2)
        case .shield, .alertShield:
            face([(4,6),(12,3),(20,6),(19,14),(16,18),(12,21),(8,18),(5,14)])
            if self == .shield { line([(8,12),(11,15),(16,9)], width: 1.8) }
            else { line([(12,8),(12,12)], width: 1.9); dot(12,15) }
        case .heat:
            face([(10,14.5),(10,5.5),(12,3.5),(14,5.5),(14,14.5),(16.2,16.4),(16,19.7),
                  (14.4,21.1),(9.6,21.1),(8,19.7),(7.8,16.4)])
            line([(12,9),(12,17.8)], width: 2.2); dot(12,17.7, radius: 2)
            line([(17,7),(20,7)]); line([(17,11),(19.3,11)])
        case .fan:
            face([(11,10),(8,6),(9,3),(13,3),(15,6),(13,10)])
            face([(14,11),(18,8),(21,9),(21,13),(18,15),(14,13)])
            face([(13,14),(16,18),(15,21),(11,21),(9,18),(11,14)])
            face([(10,13),(6,16),(3,15),(3,11),(6,9),(10,11)])
            dot(12,12, radius: 2.2)
        case .network:
            face([(4.6,9.2),(8.6,4.2),(12.6,9.2),(10.1,9.2),(10.1,18.5),(7.1,18.5),(7.1,9.2)])
            face([(11.5,14.8),(14,14.8),(14,5.5),(17,5.5),(17,14.8),(19.5,14.8),(15.5,19.8)])
        case .awake:
            face([(4.5,9),(16.5,9),(16.5,14),(13.5,17),(7.5,17),(4.5,14)])
            line([(16.8,10),(20,10),(20,13),(17,14)])
            line([(3,20),(18,20)]); line([(8.5,7),(8.5,4)]); line([(12.5,7),(12.5,4)])
        case .wind:
            line([(3,8),(14,8),(17,5),(15,3.5)], width: 1.8)
            line([(3,12),(18,12),(21,9),(19,7.5)], width: 1.8)
            line([(3,16),(12,16),(15,19),(13,21)], width: 1.8)
        case .scissors:
            ring(6,16.4,radius: 3); ring(6,7.6,radius: 3)
            line([(8.6,9),(20,17)], width: 1.9); line([(8.6,15),(20,7)], width: 1.9)
        case .keyboard:
            tile(3, 6.5, 21, 17.5)
            for x: CGFloat in [7,10.3,13.7,17] { dot(x,10.5, radius: 0.7) }
            line([(8.7,14),(15.3,14)], width: 1.15)
        case .settings:
            for (y, x): (CGFloat, CGFloat) in [(6,8),(12,15),(18,10)] {
                line([(4,y),(20,y)]); ring(x,y,radius: 2.05)
            }
        case .moon:
            face([(9,3.5),(6,7),(5,12),(7,17),(12,20),(17,19),(20.5,15.5),(15.7,15.7),
                  (11.3,13.2),(9,8.8)])
            dot(16,7, radius: 1.3); dot(20,5, radius: 0.8)
        case .alert:
            face([(5,17),(7.3,13.5),(7.3,8),(10,5.1),(14,5.1),(16.7,8),(16.7,13.5),(19,17)])
            line([(10,20),(14,20)]); dot(12,3.9)
        case .calendar:
            tile(4, 6, 20, 20)
            line([(8,4),(8,8)]); line([(16,4),(16,8)]); line([(4.5,10),(19.5,10)])
            line([(12,13),(12,15),(15,16)])
        case .globe:
            ring(12,12,radius: 8.2)
            line([(4.3,12),(19.7,12)])
            line([(12,4),(9.2,7),(8.4,12),(9.2,17),(12,20)])
            line([(12,4),(14.8,7),(15.6,12),(14.8,17),(12,20)])
        case .power:
            face([(8.5,5),(5.5,7.6),(4.1,12),(5.6,17),(9.5,20),(14.5,20),(18.4,17),(19.9,12),
                  (18.5,7.6),(15.5,5),(15.5,9.3),(17,12),(16,15.2),(13.7,17),(10.3,17),
                  (8,15.2),(7,12),(8.5,9.3)])
            line([(12,3.5),(12,11)], width: 2.1)
        case .record:
            ring(12,12,radius: 8); dot(12,12,radius: 3.5)
        case .package:
            face([(4,7),(12,3.5),(20,7),(20,17),(12,21),(4,17)])
            line([(4.5,7.5),(12,11),(19.5,7.5)]); line([(12,11),(12,20)])
        case .update, .info:
            ring(12,12,radius: 8.4)
            if self == .info { dot(12,8); line([(12,11),(12,16)], width: 1.9) }
            else { line([(12,6.8),(12,16.4)]); line([(8.3,13),(12,16.7),(15.7,13)]) }
        case .gpu:
            tile(4.5, 5.5, 20.5, 16.5)
            line([(4.5,8),(2.8,8),(2.8,18)])
            line([(8,16.5),(8,19),(15,19),(15,16.5)])
            ring(12,11,radius: 3.2); dot(12,11)
            dot(17.5,8.5, radius: 0.75)
        case .bluetooth:
            tile(4.5, 3.5, 19.5, 20.5)
            line([(8,15.5),(15.8,8.3),(12.1,5.8),(12.1,18.2),(15.8,15.7),(8,8.6)], width: 1.45)
        case .sun:
            ring(12,12,radius: 4.5)
            for (a,b): (Vertex,Vertex) in [
                ((12,2.8),(12,5)), ((12,19),(12,21.2)), ((2.8,12),(5,12)), ((19,12),(21.2,12)),
                ((5.5,5.5),(7.3,7.3)), ((16.7,16.7),(18.5,18.5)),
                ((5.5,18.5),(7.3,16.7)), ((16.7,7.3),(18.5,5.5))
            ] { line([a,b], width: 1.35) }
        case .hand:
            face([(7,12),(7,7),(9,6),(9,11),(10,4),(12,4),(12,10),(13,3.8),(15,4.8),(15,11),
                  (16,6),(18,7),(18,14),(16.5,20),(10,20),(5,15),(4.5,12.5),(6,11)])
        case .warning:
            face([(12,3.6),(21,19.5),(3,19.5)])
            line([(12,8.5),(12,13)], width: 1.7); dot(12,16)
        case .lightning:
            face([(13.7,3),(5.8,13),(11,13),(10.3,21),(18.4,10.2),(13,10.2)])
        case .pen, .marker:
            face([(6,13.5),(16.1,3.5),(20.7,8.2),(10.4,18.3),(4.3,20.1)])
            line([(13.7,5.9),(18.2,10.5)])
            if self == .marker { line([(11.8,20.3),(20.8,20.3)], width: 1.9) }
        case .text:
            line([(5,7),(5,5),(19,5),(19,7)]); line([(12,5),(12,19)], width: 2.2)
            line([(8.5,19),(15.5,19)])
        case .pixels:
            for row in 0..<3 {
                for column in 0..<3 {
                    let x = CGFloat(column) * 5.2 + 4.8
                    let y = CGFloat(row) * 5.2 + 4.8
                    face([(x,y),(x+3.9,y),(x+3.9,y+3.9),(x,y+3.9)], solid: (row+column).isMultiple(of: 2))
                }
            }
        case .redact:
            tile(3.5, 6, 20.5, 18)
            line([(6,12),(17.9,12)], width: 4.3)
        case .copy:
            tile(8, 3.5, 20, 16.5)
            tile(4, 7.5, 16, 20.5)
            line([(7.5,12),(12.5,12)]); line([(7.5,15.5),(12.5,15.5)])
        case .save:
            face([(4,14),(7,14),(9,16.5),(15,16.5),(17,14),(20,14),(20,20),(4,20)])
            line([(12,3.5),(12,12)]); line([(8.5,9),(12,12.5),(15.5,9)])
        }
    }
}

private extension Color {
    init(iconRGB rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xff) / 255,
                  green: Double((rgb >> 8) & 0xff) / 255,
                  blue: Double(rgb & 0xff) / 255)
    }
}
