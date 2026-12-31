import Foundation
import CryptoKit

/// Each book has its own paper, seals and card assembly.
enum ReadingFolioNativeBook: String, CaseIterable {
    case aic, met, nasa, wiktionary, wgd, hanzi, apod, rijksmuseum
    var volumeFolder: String { rawValue + "/volume" }
    var cardFolder: String { rawValue + "/cards" }
    var accessibilityName: String { self == .rijksmuseum ? "金光长廊" : self == .apod ? "一日一宇宙" : self == .aic ? "画间盛放" : self == .met ? "万象宝阁" : self == .nasa ? "星海航仪" : self == .wiktionary ? "万语旅函" : self == .hanzi ? "字构之庭" : "词根森林" }
    var pageWidth: Double { self == .apod ? 0.245 : self == .nasa ? 0.25 : 0.21 }
    var pageHeight: Double { self == .apod ? 0.260 : self == .nasa ? 0.21 : 0.2823 }
    var cardMeshCount: Int { self == .aic ? 21 : self == .met || self == .hanzi || self == .apod || self == .rijksmuseum ? 9 : self == .wiktionary ? 11 : 8 }
    var pendantFollowsTag: Bool { self != .aic && self != .hanzi }
    var pendantUsesUpperTagEyelet: Bool { self == .wiktionary || self == .wgd || self == .apod }
    var usesStampedNativePage: Bool { self == .nasa || self == .wiktionary || self == .wgd || self == .hanzi }
    /// The forest card sits deeper in the pocket; clear both tall lobes before lifting.
    var cardTravel: Double { self == .apod ? 0.105 : self == .wgd ? 0.120 : 0.095 }
    var mirrorsLeftLayout: Bool { self == .apod || self == .rijksmuseum }
    var cardSlidesSideways: Bool { self == .apod }
    /// The crescent extends beyond the side sleeve; retain 6mm more clearance on the same stamp arc.
    var stampClearance: Double { self == .apod ? 0.006 : 0 }
    /// Leave time to see Hanzi/APOD extraction, airborne transport, and landing.
    var cardClockRate: Double { self == .hanzi || self == .apod ? 0.62 : 1 }
    /// APOD leaves its side sleeve, rises clear, then rests on the sleeve face.
    /// Joined cubic segments have matching velocities; the shared lift clock eases both ends.
    private func apodCardOffset(_ progress: Double) -> SIMD3<Double> {
        let t = progress.isFinite ? min(1, max(0, progress)) : 0
        func curve(_ u: Double, _ a: SIMD3<Double>, _ b: SIMD3<Double>,
                   _ c: SIMD3<Double>, _ d: SIMD3<Double>) -> SIMD3<Double> {
            let v=1-u
            return a*(v*v*v) + b*(3*v*v*u) + c*(3*v*u*u) + d*(u*u*u)
        }
        if t <= 0.36 {
            return curve(t/0.36, .zero, SIMD3(0.014,0,0),
                         SIMD3(0.040,0.00008,0), SIMD3(0.052,0.00008,0))
        }
        if t <= 0.72 {
            return curve((t-0.36)/0.36, SIMD3(0.052,0.00008,0), SIMD3(0.064,0.00008,0),
                         SIMD3(0.064,0.034,0.005), SIMD3(0.010,0.034,0.007))
        }
        return curve((t-0.72)/0.28, SIMD3(0.010,0.034,0.007), SIMD3(-0.032,0.034,0.008555555555555556),
                     SIMD3(-0.06935,0.019,0.010), SIMD3(-0.06935,0.0026,0.010))
    }
    func cardOffset(_ progress: Double) -> SIMD3<Double> {
        if self == .apod { return apodCardOffset(progress) }
        return SIMD3(cardLateral(progress),cardElevation(progress),-cardTravel*cardAdvance(progress))
    }
    /// A brief inward trail keeps the hanging tag near the card while it clears the mouth.
    /// Progress-based rotation makes interruption/return follow the exact same attachment pose.
    func cardTagYaw(_ progress: Double) -> Double {
        guard self == .apod, progress.isFinite else { return 0 }
        let u=min(1,max(0,(progress-0.12)/0.70)), wave=sin(.pi*u)
        return -0.62*wave*wave
    }
    /// Jade corners release before extraction; returning uses the identical path backwards.
    func mountOpening(_ progress: Double) -> Double {
        guard self == .hanzi, progress.isFinite else { return 0 }
        let t = min(1, max(0, progress / 0.18))
        return t*t*(3-2*t)
    }
    func cardAdvance(_ progress: Double) -> Double {
        let t = progress.isFinite ? min(1, max(0, progress)) : 0
        guard self == .hanzi else { return t }
        let q = min(1, max(0, (t-0.18)/0.82)), u = q*q*(3-2*q)
        // Cubic flight: vertical take-off/landing tangents, one continuous transport.
        return u*u*(3-2*u)
    }
    /// Side displacement happens during the airborne transport, not a separate corner.
    func cardLateral(_ progress: Double) -> Double {
        if self == .apod { return apodCardOffset(progress).x }
        guard self == .hanzi, progress.isFinite else { return 0 }
        return 0.026 * cardAdvance(progress)
    }
    /// Met's taller pocket needs a low guided extraction before the card lifts clear.
    /// The original AIC trajectory remains byte-for-byte equivalent at every progress.
    func cardElevation(_ progress: Double) -> Double {
        let t = progress.isFinite ? min(1, max(0, progress)) : 0
        guard self != .aic else { return 0.012 * t }
        func ease(_ value: Double) -> Double {
            let x = min(1, max(0, value)); return x*x*(3-2*x)
        }
        if self == .apod { return apodCardOffset(progress).y }
        if self == .hanzi {
            let u = ease((t-0.18)/0.82)
            // Bezier control heights 0 / 80mm / 80mm / 12mm.
            return 0.24*u*(1-u) + 0.012*u*u*u
        }
        if self == .met || self == .wgd || self == .rijksmuseum { return 0.0005 * ease(t/0.15) + 0.0115 * ease((t-0.9)/0.1) }
        if self == .wiktionary { return 0.00015 * ease(t/0.15) + 0.01185 * ease((t-0.9)/0.1) }
        return 0.00035 * ease(t/0.15) + 0.01165 * ease((t-0.9)/0.1)
    }
}

/// Bundled, offline-authored geometry/material properties. Never a rendered flipbook.
struct ReadingFolioVolumeAsset: Decodable {
    struct Material: Decodable {
        let color: [Double], roughness: Double, metalness: Double
        let texture: String?, normal: String?
        var roughnessTexture: String? = nil, metalnessTexture: String? = nil
    }
    struct Element: Decodable { let material: String, offset: Int, indexCount: Int }
    struct Mesh: Decodable {
        let name: String, group: String
        let vertexOffset: Int, vertexCount: Int
        let elements: [Element]
    }
    let version: Int, unit: String, pageWidth: Double, pageHeight: Double
    let sourceID: String?
    let stride: Int, byteCount: Int, sha256: String, sourceSceneSHA256: String
    let materials: [String: Material], meshes: [Mesh], textures: [String: String]
    var book: ReadingFolioNativeBook? {
        if version == 1 && sourceID == nil { return .aic }
        if version == 2 && sourceID == "met" { return .met }
        if version == 3 && sourceID == "nasa" { return .nasa }
        if version == 4 && sourceID == "wiktionary" { return .wiktionary }
        if version == 5 && sourceID == "wgd" { return .wgd }
        if version == 6 && sourceID == "hanzi" { return .hanzi }
        if version == 7 && sourceID == "apod" { return .apod }
        if version == 8 && sourceID == "rijksmuseum" { return .rijksmuseum }
        return nil
    }

    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func fault(_ reason: String) -> NSError {
        NSError(domain: "ReadingFolioVolume", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
    }

    /// A bound leaf has permanent front/back artwork and stays in the scene after landing.
    /// Its reverse carries the same authored paper relief as a resting face; no texture swap.
    func boundSheet(_ source: Data) -> (mesh: Mesh, data: Data) {
        let paper = meshes.first { $0.group == "paper" }!, count = meshes.first { $0.group == "paper" }!.vertexCount
        let base = source.subdata(in: paper.vertexOffset..<(paper.vertexOffset + count*32))
        var reverse = base
        let rest = 0.055, height = ReadingFolioPaperCurl.middle*(1+cos(rest))
        reverse.withUnsafeMutableBytes { raw in
            for i in 0..<count {
                func read(_ c: Int) -> Double { Double(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset:i*32+c*4,as:UInt32.self)))) }
                let values = [(0,-read(0)-sin(rest)*height),(1,cos(rest)*height-read(1)),
                              (3,-read(3)),(4,-read(4)),(6,1-read(6))]
                for (c,value) in values { raw.storeBytes(of:Float(value).bitPattern.littleEndian,toByteOffset:i*32+c*4,as:UInt32.self) }
            }
        }
        var bytes = base; bytes.append(reverse)
        let front = paper.elements.first { $0.material == "paperFront" }!
        var elements: [Element] = []
        for element in paper.elements {
            let incoming = element.material == "paperBack" ? front : element, offset = bytes.count
            source.withUnsafeBytes { raw in
                for i in 0..<incoming.indexCount {
                    var index = UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:incoming.offset+i*4,as:UInt32.self))
                    if element.material == "paperBack" { index += UInt32(count) }
                    var little = index.littleEndian
                    withUnsafeBytes(of:&little) { bytes.append(contentsOf:$0) }
                }
            }
            elements.append(Element(material:element.material,offset:offset,indexCount:incoming.indexCount))
        }
        return (Mesh(name:paper.name+" permanent bound leaf",group:"paper",vertexOffset:0,vertexCount:count*2,elements:elements),bytes)
    }

    func validate(_ data: Data) throws {
        guard let book, unit == "metre", stride == 32, byteCount == data.count,
              data.count < 32_000_000, pageWidth == book.pageWidth, pageHeight == book.pageHeight,
              Self.digest(data) == sha256, meshes.count == (book == .aic ? 10 : 7),
              meshes.filter({ $0.group == "paper" }).count == 1,
              meshes.filter({ $0.group == "stamp" }).count == (book == .aic ? 4 : 1),
              meshes.filter({ $0.group == "support" }).count == 5 else {
            throw Self.fault("三维册页资源校验未通过")
        }
        guard ["paperFront", "paperBack", "paperEdge"].allSatisfy({ materials[$0] != nil }),
              ["paper-blank.png", "paper-stamped.png", "paper-normal.png"].allSatisfy({ textures[$0] != nil }),
              Set(meshes.map(\.name)).count == meshes.count else { throw Self.fault("三维册页必要资源缺失") }
        if book == .apod || book == .rijksmuseum {
            guard textures["reading-paper.png"] != nil, textures["emblem-mask-color.png"] != nil else {
                throw Self.fault("本册纸纹与纹章缺失")
            }
        }
        func range(_ offset: Int, _ count: Int, _ size: Int) -> Bool {
            offset >= 0 && offset % 4 == 0 && count > 0 && count <= 2_000_000 &&
            offset <= data.count && count <= (data.count - offset) / size
        }
        for material in materials.values {
            guard material.color.count == 3, material.color.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
                  material.roughness.isFinite, (0...1).contains(material.roughness),
                  material.metalness.isFinite, (0...1).contains(material.metalness) else { throw Self.fault("三维材质参数无效") }
            for name in [material.texture, material.normal, material.roughnessTexture, material.metalnessTexture].compactMap({ $0 }) {
                guard textures[name] != nil else { throw Self.fault("三维材质贴图缺失") }
            }
        }
        for name in textures.keys {
            guard name.hasSuffix(".png"), !name.contains("/"), !name.contains("..") else { throw Self.fault("三维材质路径无效") }
        }
        for mesh in meshes {
            guard ["paper", "stamp", "support"].contains(mesh.group), range(mesh.vertexOffset, mesh.vertexCount, stride),
                  !mesh.elements.isEmpty else { throw Self.fault("三维网格范围无效") }
            try data.withUnsafeBytes { raw in
                for vertex in 0..<mesh.vertexCount {
                    for channel in 0..<8 {
                        let bits = raw.loadUnaligned(fromByteOffset: mesh.vertexOffset + vertex * stride + channel * 4, as: UInt32.self)
                        guard Float(bitPattern: UInt32(littleEndian: bits)).isFinite else { throw Self.fault("三维顶点包含无效数值") }
                    }
                }
                for element in mesh.elements {
                    guard materials[element.material] != nil, element.indexCount % 3 == 0,
                          range(element.offset, element.indexCount, 4) else { throw Self.fault("三维索引范围无效") }
                    for i in 0..<element.indexCount {
                        let index = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: element.offset + i * 4, as: UInt32.self))
                        guard index < mesh.vertexCount else { throw Self.fault("三维顶点索引越界") }
                    }
                }
            }
        }
    }
}
