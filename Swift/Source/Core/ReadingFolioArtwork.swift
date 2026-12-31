import UIKit
import ImageIO

enum ReadingFolioArtwork {
    static var folder: URL {
        (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("ReadingFolioAssets", isDirectory: true)
    }

    static let gold = UIColor(red:0.83,green:0.70,blue:0.48,alpha:1)
    static let paper = UIColor(red:0.94,green:0.89,blue:0.77,alpha:1)
    static let ink = UIColor(red:0.20,green:0.19,blue:0.18,alpha:1)
    static let cache = NSCache<NSString, UIImage>()
    static func color(_ value: UInt32) -> UIColor {
        UIColor(red:CGFloat((value>>16)&255)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:1)
    }
    static func font(_ size: CGFloat) -> UIFont {
        UIFont(name: "Songti SC", size: size) ?? .systemFont(ofSize:size)
    }
    static func asset(_ name: String) -> UIImage? {
        if let image = cache.object(forKey:name as NSString) { return image }
        guard let src = CGImageSourceCreateWithURL(folder.appendingPathComponent(name+".png") as CFURL,nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:1536,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { return nil }
        let image = UIImage(cgImage:cg); cache.setObject(image,forKey:name as NSString,cost:cg.width*cg.height*4)
        cache.totalCostLimit = 48*1024*1024; return image
    }
}
