import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct TimeMdPairingQRCodeView: View {
    let value: String
    var size: CGFloat = 240

    var body: some View {
        Group {
            if let image = qrCodeImage {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: size, height: size)
                    .accessibilityLabel("Android pairing QR code")
            } else {
                ContentUnavailableView(
                    "QR Code Unavailable",
                    systemImage: "qrcode",
                    description: Text("Copy the pairing code instead.")
                )
                .frame(width: size, height: size)
            }
        }
    }

    private var qrCodeImage: NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }

        let scale = max(1, floor(size / output.extent.width))
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }
}
