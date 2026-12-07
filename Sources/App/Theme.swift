import AppKit

enum Theme {
    enum Layout {
        static let tabBarHeight: CGFloat = 36
        static let navBarHeight: CGFloat = 40
        static let toolbarHeight: CGFloat = 36
        static let statusBarHeight: CGFloat = 26
        static let sidebarWidth: CGFloat = 196
        static let sidebarMinWidth: CGFloat = 160
        static let sidebarMaxWidth: CGFloat = 300
        static let listRowHeight: CGFloat = 30
        static let trafficLightSafeWidth: CGFloat = 78
    }

    static var windowBackground: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x1C1D20)
                : NSColor(hex: 0xFFFFFF)
        }
    }

    static var titleBarBackground: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x2A2C32)
                : NSColor(hex: 0xECEEF1)
        }
    }

    static var toolbarBackground: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x222428)
                : NSColor(hex: 0xF8F9FA)
        }
    }

    static var sidebarBackground: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x23252A)
                : NSColor(hex: 0xF3F4F6)
        }
    }

    static var inputBackground: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x18191D)
                : NSColor(hex: 0xFFFFFF)
        }
    }

    static var inputBorder: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x3E424B)
                : NSColor(hex: 0xCFD4DC)
        }
    }

    static var border: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x383B42)
                : NSColor(hex: 0xDCDFE4)
        }
    }

    static var softBorder: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x2C2F36)
                : NSColor(hex: 0xEBEDF0)
        }
    }

    static var primaryText: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0xECEEF2)
                : NSColor(hex: 0x1C1E21)
        }
    }

    static var secondaryText: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0xA0A7B4)
                : NSColor(hex: 0x616771)
        }
    }

    static var mutedText: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x6F7683)
                : NSColor(hex: 0x8B929E)
        }
    }

    static var hoverFill: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.068)
                : NSColor.black.withAlphaComponent(0.055)
        }
    }

    static var accent: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? NSColor(hex: 0x0A84FF)
                : NSColor(hex: 0x007AFF)
        }
    }

    static var pinColor: NSColor {
        NSColor(hex: 0xF59E0B)
    }
}

private extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}
