import SwiftUI
#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#endif

public extension PlatformImage {
    static func dokiNamed(_ name: String) -> PlatformImage? {
        #if canImport(UIKit)
        UIImage(named: name)
        #elseif canImport(AppKit)
        NSImage(named: name)
        #endif
    }

    static func dokiFromCGImage(_ cgImage: CGImage) -> PlatformImage {
        #if canImport(UIKit)
        UIImage(cgImage: cgImage)
        #elseif canImport(AppKit)
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #endif
    }

    var dokiCGImage: CGImage? {
        #if canImport(UIKit)
        cgImage
        #elseif canImport(AppKit)
        cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    var dokiByteCost: Int {
        if let cg = dokiCGImage {
            return cg.bytesPerRow * cg.height
        }
        return max(1, Int(size.width) * 4 * Int(size.height))
    }

    func dokiPreparedForDisplay() -> PlatformImage {
        #if canImport(UIKit)
        preparingForDisplay() ?? self
        #else
        self
        #endif
    }
}

public extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #elseif canImport(AppKit)
        if let cgImage = platformImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            self.init(decorative: cgImage, scale: 1.0)
        } else {
            self.init(nsImage: platformImage)
        }
        #endif
    }
}
