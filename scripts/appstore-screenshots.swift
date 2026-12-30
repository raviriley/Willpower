import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Puts each capture on a purple page under a caption. scripts/appstore-screenshots.sh compiles and runs it:
// appstore-screenshots <folder with captures> <output folder>

/// The demo screens in `WillpowerMobile/Demo.swift` and their captions, in the order the App Store shows them.
let captions = [
    ("store-home", "Block distracting\napps and websites"),
    ("store-start", "Lock a block so you\ncan't end it early"),
    ("store-new-list", "Start from a template\nor make your own list"),
    ("store-schedule", "Start blocks\non a schedule"),
    ("setup-commitment", "Wait a day before you\ncan remove an app"),
    ("store-allowlist", "Allow only the\nwebsites you need"),
]

struct Layout {
    let captionHeight: CGFloat, fontSize: CGFloat, screenWidth: CGFloat, cornerRadius: CGFloat, bezel: CGFloat
}

let layouts = [
    "iphone": Layout(captionHeight: 480, fontSize: 112, screenWidth: 1010, cornerRadius: 150, bezel: 18),
    "ipad": Layout(captionHeight: 420, fontSize: 116, screenWidth: 1650, cornerRadius: 48, bezel: 26),
]

struct Page: View {
    let caption: String
    let capture: CGImage
    let layout: Layout

    var body: some View {
        let width = CGFloat(capture.width), height = CGFloat(capture.height)
        VStack(spacing: 0) {
            Text(caption)
                .font(.system(size: layout.fontSize, weight: .bold))
                .tracking(-layout.fontSize * 0.015)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .fixedSize()
                .frame(height: layout.captionHeight)
            Image(decorative: capture, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: layout.screenWidth, height: layout.screenWidth * height / width)
                .clipShape(.rect(cornerRadius: layout.cornerRadius))
                .padding(layout.bezel)
                .background(Color(white: 0.06), in: .rect(cornerRadius: layout.cornerRadius + layout.bezel))
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height)
        .background(LinearGradient(colors: [Color(red: 0.47, green: 0.36, blue: 0.84), Color(red: 0.33, green: 0.21, blue: 0.70)],
                                   startPoint: .top, endPoint: .bottom))
    }
}

/// App Store Connect refuses images with an alpha channel, so this draws the page into one without.
@MainActor func render(_ page: Page) -> CGImage? {
    guard let image = ImageRenderer(content: page).cgImage,
          let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}

let captures = URL(filePath: CommandLine.arguments[1]), output = URL(filePath: CommandLine.arguments[2])
for (device, layout) in layouts {
    // asc finds the language by the name of the innermost folder.
    let folder = output.appending(path: "\(device)/en-US")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (index, (screen, caption)) in captions.enumerated() {
        let input = captures.appending(path: "\(device)-\(screen).png"), file = folder.appending(path: "\(index + 1)-\(screen).png")
        guard let capture = NSBitmapImageRep(data: try Data(contentsOf: input))?.cgImage,
              let page = render(Page(caption: caption, capture: capture, layout: layout)),
              let png = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { fatalError("Could not draw \(input.path)") }
        CGImageDestinationAddImage(png, page, nil)
        guard CGImageDestinationFinalize(png) else { fatalError("Could not write \(file.path)") }
    }
}
