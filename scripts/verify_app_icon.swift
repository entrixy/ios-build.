import Foundation
import CoreGraphics
import ImageIO

func fail(_ message: String) throws -> Never {
    throw NSError(domain:"EntrixyAppIcon",code:1,userInfo:[NSLocalizedDescriptionKey:message])
}
func verify(_ url: URL) throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
          let image = CGImageSourceCreateImageAtIndex(source,0,nil), image.width == image.height else {
        try fail("Missing square app icon: " + url.lastPathComponent)
    }
    let width = image.width, height = image.height
    var pixels = [UInt8](repeating:0,count:width*height*4)
    try pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data:buffer.baseAddress,width:width,height:height,bitsPerComponent:8,
            bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { try fail("Could not read icon pixels") }
        context.draw(image,in:CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height)))
    }
    var left = width, right = -1, top = height, bottom = -1
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y*width+x)*4
            guard pixels[offset+3] == 255 else { try fail("App icon must have an opaque background") }
            if min(pixels[offset],pixels[offset+1],pixels[offset+2]) < 200 {
                left = min(left,x); right = max(right,x); top = min(top,y); bottom = max(bottom,y)
            }
        }
    }
    guard right >= left, bottom >= top else { try fail("Missing original mark") }
    let markWidth = Double(right-left+1), markHeight = Double(bottom-top+1)
    let ratio = markWidth/markHeight, expected = 36.7/68.2
    let tolerance = width >= 512 ? 0.005 : 0.025 // Pixel rounding of compiled small icons.
    guard abs(ratio-expected) < tolerance, markHeight/Double(height) > 0.4, markHeight/Double(height) < 0.75,
          abs(Double(left+right)/2-Double(width-1)/2) <= max(2,Double(width)*0.005),
          abs(Double(top+bottom)/2-Double(height-1)/2) <= max(2,Double(height)*0.005) else {
        try fail("Original mark proportions/placement changed in " + url.lastPathComponent + ": ratio=" + String(ratio))
    }
    print("Verified original app-icon proportions:",url.lastPathComponent,width,height,"mark",right-left+1,bottom-top+1)
}
let paths = Array(CommandLine.arguments.dropFirst())
guard !paths.isEmpty else { try fail("Provide source icon and/or compiled app bundle") }
for path in paths {
    let url = URL(fileURLWithPath:path)
    var directory = ObjCBool(false)
    guard FileManager.default.fileExists(atPath:path,isDirectory:&directory) else { try fail("Missing icon input") }
    if directory.boolValue {
        let icons = try FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:nil)
            .filter { ($0.lastPathComponent.hasPrefix("AppIcon") || $0.lastPathComponent.hasPrefix("EntrixyIcon")) && $0.pathExtension.lowercased() == "png" }
        guard !icons.isEmpty else { try fail("Compiled application contains no AppIcon PNGs") }
        for icon in icons { try verify(icon) }
    } else { try verify(url) }
}
