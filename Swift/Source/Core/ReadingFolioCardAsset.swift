import Foundation
import CoreGraphics

/// Coordinates of the impression in each interior atlas or standalone mask.
struct ReadingFolioReadingEmblem {
    let book: ReadingFolioNativeBook
    let artwork: String
    let crop: CGRect // Unit rectangle, measured against each unmodified source atlas.
    let color: UInt32
    static func source(_ id: String) -> Self? {
        switch id {
        case "aic": return Self(book: .aic, artwork: "Emblems/aic",
            crop: CGRect(x: 974.0/1536, y: 610.0/1024, width: 292.0/1536, height: 278.0/1024), color: 0x8B392F)
        case "met": return Self(book: .met, artwork: "Emblems/met",
            crop: CGRect(x: 1240.0/1536, y: 630.0/1024, width: 218.0/1536, height: 206.0/1024), color: 0x31568C)
        case "nasa": return Self(book: .nasa, artwork: "Emblems/nasa",
            crop: CGRect(x: 941.0/1774, y: 558.0/887, width: 339.0/1774, height: 226.0/887), color: 0x233D61)
        case "wiktionary": return Self(book: .wiktionary, artwork: "Emblems/wiktionary",
            crop: CGRect(x: 1202.0/1536, y: 675.0/1024, width: 251.0/1536, height: 261.0/1024), color: 0x294A70)
        case "wgd": return Self(book: .wgd, artwork: "Emblems/wgd",
            crop: CGRect(x: 1063.0/1536, y: 176.0/1024, width: 340.0/1536, height: 316.0/1024), color: 0x405534)
        case "hanzi": return Self(book: .hanzi, artwork: "hanzi/volume/emblem-mask-color",
            crop: CGRect(x: 0, y: 0, width: 1, height: 1), color: 0x46503A)
        case "apod": return Self(book: .apod, artwork: "apod/volume/emblem-mask-color",
            crop: CGRect(x: 0, y: 0, width: 1, height: 1), color: 0x344B6B)
        case "rijksmuseum": return Self(book: .rijksmuseum, artwork: "rijksmuseum/volume/emblem-mask-color",
            crop: CGRect(x: 0, y: 0, width: 1, height: 1), color: 0x284C7A)
        default: return nil
        }
    }
    /// Select the original red/blue ink, leaving the cream paper fully transparent.
    /// Ratios are invariant under the bitmap context's premultiplied-alpha storage.
    func inkAlpha(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) -> UInt8 {
        // The three mask textures encode ink density as white on black.
        if book == .hanzi || book == .apod || book == .rijksmuseum { return min(red, alpha) }
        if book == .wgd {
            guard alpha > 0 else { return 0 }
            // Original olive ink is warm, not strictly green-dominant. This is the
            // same sRGB threshold used by the physical seal.
            return Double(max(red, green, blue)) / Double(alpha) < 0.54 ? alpha : 0
        }
        if book == .nasa {
            guard alpha > 0 else { return 0 }
            guard Double(red) <= Double(blue) + 3*Double(alpha)/255 else { return 0 }
            // NASA's original seal includes charcoal: preserve dark neutral ink as well
            // as navy, with unpremultiplication so translucent edges cannot darken.
            let brightness = Double(max(red, green, blue)) * 255 / Double(alpha)
            let mask = min(1, max(0, (120-brightness)/60))
            return UInt8((mask * Double(alpha)).rounded())
        }
        let channel = Double(book == .aic ? red : blue)
        // Red ink has similar green/blue channels; neighboring gold has much more green.
        let excess = book == .aic ? Double(red)-Double(green)-1.2*max(0,Double(green)-Double(blue)) : Double(blue)-Double(red)
        let low = book == .aic ? 0.34 : 0.26, high = book == .aic ? 0.60 : 0.56
        let mask = min(1, max(0, (excess/max(1, channel)-low)/(high-low)))
        return UInt8((mask * Double(alpha)).rounded())
    }
    static func opacity(expansion: Double) -> Double {
        guard expansion.isFinite else { return 0 }
        return 0.13 * min(1, max(0, (expansion-0.25)/0.75))
    }
    /// The NASA crop shares a small lower-left corner with the album's gilt mount.
    /// This measured corner is outside the entire oval impression, including its worn rim.
    func includesInkPixel(x: Int, y: Int, width: Int, height: Int) -> Bool {
        if book == .wgd {
            guard width > 0, height > 0 else { return false }
            // Preserve the complete round impression while excluding the neighboring
            // gilt border and tag shoulder, exactly as in the source page shader.
            let px = 1063 + (Double(x)+0.5)*340/Double(width)
            let py = 176 + (Double(y)+0.5)*316/Double(height)
            let dx = (px-1231)/165, dy = (py-331)/159
            return dx*dx + dy*dy < 1
        }
        return book != .nasa || !(Double(x) < Double(width)*0.16 && Double(y) > Double(height)*0.90)
    }
}

/// Immutable component data for one card.
struct ReadingFolioCardAsset: Decodable {
    struct Mount: Decodable {
        let pivot: [Double]
        let openingRadians: Double
    }
    let version: Int, unit: String, stride: Int, byteCount: Int
    let sourceID: String?
    let sha256: String, sourceSceneSHA256: String
    let materials: [String: ReadingFolioVolumeAsset.Material]
    let meshes: [ReadingFolioVolumeAsset.Mesh], textures: [String: String]
    let joint: [Double], tasselJoint: [Double]
    var pendantJoint: [Double]? = nil
    var mounts: [String: Mount]? = nil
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
    func validate(_ data: Data) throws {
        func fail() throws -> Never { throw ReadingFolioVolumeAsset.fault("卡片配件资源校验未通过") }
        guard let book else { try fail() }
        let groups: Set<String> = book == .aic ? ["card","pocket","carrier","tag","charm","tassel","occluder"] : book == .hanzi ? ["card","pocket","mount","carrier","tag","charm","tassel"] : book == .wiktionary ? ["card","pocket","carrier","tag","charm","tassel"] : ["card","pocket","carrier","tag","charm"]
        guard unit == "metre", stride == 32, byteCount == data.count,
              data.count < 32_000_000, sha256 == ReadingFolioVolumeAsset.digest(data),
              meshes.count == book.cardMeshCount, Set(meshes.map(\.name)).count == meshes.count,
              joint.count == 3, tasselJoint.count == 3,
              (joint + tasselJoint).allSatisfy(\.isFinite),
              Set(meshes.map(\.group)) == groups,
              meshes.filter({ $0.group == "card" }).count == 1 else { try fail() }
        func range(_ offset: Int, _ count: Int, _ bytes: Int) -> Bool {
            offset >= 0 && offset % 4 == 0 && count > 0 && count <= 2_000_000 &&
            offset <= data.count && count <= (data.count - offset) / bytes
        }
        for (name,m) in materials {
            guard !name.isEmpty, m.color.count == 3, m.color.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
                  m.roughness.isFinite, (0...1).contains(m.roughness), m.metalness.isFinite, (0...1).contains(m.metalness),
                  [m.texture,m.normal,m.roughnessTexture,m.metalnessTexture].compactMap({ $0 }).allSatisfy({ textures[$0] != nil }) else { try fail() }
        }
        if book == .hanzi {
            guard let mounts, mounts.count == 3,
                  Set(mounts.keys) == Set(meshes.filter { $0.group == "mount" }.map(\.name)),
                  let pendantJoint, pendantJoint.count == 3,
                  pendantJoint.allSatisfy({ $0.isFinite && abs($0) < 1 }),
                  meshes.filter({ $0.group == "pocket" }).count == 1 else { try fail() }
            for mount in mounts.values {
                guard mount.pivot.count == 3, mount.pivot.allSatisfy({ $0.isFinite && abs($0) < 1 }),
                      mount.openingRadians.isFinite, (Double.pi/2...Double.pi*0.65).contains(abs(mount.openingRadians)) else { try fail() }
            }
        } else if mounts != nil || pendantJoint != nil { try fail() }
        let required = book == .rijksmuseum ? ["card-color.png","card-normal.png","pocket-color.png","pocket-normal.png","pocket-roughness.png","pocket-metallic.png","tag-color.png","tag-normal.png","tag-roughness.png","tag-metallic.png"] : book == .apod ? ["card-color.png","pocket-color.png","pocket-normal.png","tag-color.png","pearl-charm-color.png","pearl-charm-normal.png"] : book == .aic ? ["card-color.png","pocket-color.png","tag-color.png","lion-color.png"] : book == .met ?
            ["card-color.png","pocket-color.png","backing-color.png","tag-color.png","enamel-charm-color.png"] :
            book == .nasa ? ["card-color.png","pocket-color.png","pocket-normal.png","pocket-roughness.png","pocket-metallic.png","moon-color.png","tag-color.png","enamel-charm-color.png"] : book == .wgd ?
            ["card-color.png","card-normal.png","pocket-color.png","pocket-normal.png","pocket-roughness.png","pocket-metallic.png","pocketRear-color.png","pocketRear-normal.png","pocketRear-roughness.png","pocketRear-metallic.png","tag-color.png","tag-normal.png","tag-roughness.png","tag-metallic.png"] :
            book == .hanzi ? ["card-color.png","card-normal.png","tag-color.png","tag-normal.png"] + (0..<5).flatMap { [String(format: "jade%02d-color.png", $0), String(format: "jade%02d-normal.png", $0)] } :
            ["card-color.png","pocket-color.png","pocket-normal.png","pocket-roughness.png","pocket-metallic.png","backing-color.png","slip0-color.png","slip1-color.png","tag-color.png"]
        if book == .nasa || book == .wiktionary || book == .wgd || book == .rijksmuseum {
            guard materials["pocket"]?.roughnessTexture == "pocket-roughness.png",
                  materials["pocket"]?.metalnessTexture == "pocket-metallic.png" else { try fail() }
        }
        if book == .wgd {
            for role in ["pocketRear", "tag"] {
                guard materials[role]?.roughnessTexture == role+"-roughness.png",
                      materials[role]?.metalnessTexture == role+"-metallic.png" else { try fail() }
            }
        }
        guard textures.keys.allSatisfy({ $0.hasSuffix(".png") && !$0.contains("/") && !$0.contains("..") }),
              required.allSatisfy({ textures[$0] != nil }) else { try fail() }
        for m in meshes {
            guard range(m.vertexOffset,m.vertexCount,stride), !m.elements.isEmpty else { try fail() }
            try data.withUnsafeBytes { raw in
                for i in 0..<m.vertexCount { for c in 0..<8 {
                    let bits=raw.loadUnaligned(fromByteOffset:m.vertexOffset+i*stride+c*4,as:UInt32.self)
                    guard Float(bitPattern:UInt32(littleEndian:bits)).isFinite else { try fail() }
                }}
                for e in m.elements {
                    guard materials[e.material] != nil, e.indexCount % 3 == 0, range(e.offset,e.indexCount,4) else { try fail() }
                    for i in 0..<e.indexCount {
                        let v=UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:e.offset+i*4,as:UInt32.self))
                        guard v < m.vertexCount else { try fail() }
                    }
                }
            }
        }
    }
}

/// Immutable CPU-only preparation. No UIKit/SceneKit objects cross this worker boundary.
/// Validation and both signed curl targets are computed once, before tapping open.
struct ReadingFolioPreparedAssets {
    struct BoundPaper {
        let mesh: ReadingFolioVolumeAsset.Mesh, data: Data, curves: [Int: Data]
    }
    let volume: ReadingFolioVolumeAsset, volumeData: Data
    let card: ReadingFolioCardAsset, cardData: Data
    let volumeImages: [String: Data], cardImages: [String: Data]
    let paperCurves: [Int: Data], cardVertices: [String: Data], cardCurves: [String: Data]
    let boundPaper: BoundPaper?

    static func key(_ name: String, back: Bool, curvature: Int = 0) -> String {
        name + "/\(back)/\(curvature)"
    }
    static func cardBase(_ mesh: ReadingFolioVolumeAsset.Mesh, data: Data, back: Bool, outwardBack: Bool = false) -> Data {
        var result = data.subdata(in: mesh.vertexOffset..<(mesh.vertexOffset + mesh.vertexCount * 32))
        if back { result.withUnsafeMutableBytes { raw in
            for i in 0..<mesh.vertexCount { for c in (outwardBack ? [1, 4] : [0, 1, 3, 4]) {
                let at = i * 32 + c * 4
                let x = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
                let y = c == 1 ? Float(ReadingFolioPaperCurl.middle * 2) - x : -x
                raw.storeBytes(of: y.bitPattern.littleEndian, toByteOffset: at, as: UInt32.self)
            }}
        }}
        return result
    }
    /// Reflect authored geometry across the spine; preserve artwork UVs and physical thickness.
    static func reflectedX(_ vertices: Data) -> Data {
        var result = vertices
        result.withUnsafeMutableBytes { raw in
            for i in 0..<(vertices.count/32) { for c in [0,3] {
                let at=i*32+c*4
                let value=Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:at,as:UInt32.self)))
                raw.storeBytes(of:(-value).bitPattern.littleEndian,toByteOffset:at,as:UInt32.self)
            }}
        }
        return result
    }
    static func reversedWinding(_ indices: Data) -> Data {
        var result=indices
        result.withUnsafeMutableBytes { raw in
            for i in stride(from:0,to:indices.count,by:12) {
                let b=raw.loadUnaligned(fromByteOffset:i+4,as:UInt32.self)
                let c=raw.loadUnaligned(fromByteOffset:i+8,as:UInt32.self)
                raw.storeBytes(of:c,toByteOffset:i+4,as:UInt32.self)
                raw.storeBytes(of:b,toByteOffset:i+8,as:UInt32.self)
            }
        }
        return result
    }
    static func load(folder: URL, book: ReadingFolioNativeBook = .aic) throws -> Self {
        let v = folder.appendingPathComponent(book.volumeFolder), c = folder.appendingPathComponent(book.cardFolder)
        let volume = try JSONDecoder().decode(ReadingFolioVolumeAsset.self, from: Data(contentsOf: v.appendingPathComponent("manifest.json")))
        let vd = try Data(contentsOf: v.appendingPathComponent("mesh.bin"), options: .mappedIfSafe)
        try volume.validate(vd)
        let card = try JSONDecoder().decode(ReadingFolioCardAsset.self, from: Data(contentsOf: c.appendingPathComponent("manifest.json")))
        let cd = try Data(contentsOf: c.appendingPathComponent("mesh.bin"), options: .mappedIfSafe)
        try card.validate(cd)
        guard volume.book == book, card.book == book else { throw ReadingFolioVolumeAsset.fault("册页与卡片来源不一致") }
        func images(_ hashes: [String: String], _ dir: URL) throws -> [String: Data] {
            var result: [String: Data] = [:]
            for (name, hash) in hashes {
                let bytes = try Data(contentsOf: dir.appendingPathComponent(name))
                guard ReadingFolioVolumeAsset.digest(bytes) == hash else { throw ReadingFolioVolumeAsset.fault("册页材质校验失败") }
                result[name] = bytes
            }
            return result
        }
        let paper = volume.meshes.first { $0.group == "paper" }!
        let paperCurves = [-1, 1].reduce(into: [Int: Data]()) { result, sign in
            result[sign] = ReadingFolioPaperCurl.targetData(paper, source: vd, reversed: sign < 0, pageWidth: volume.pageWidth)
        }
        let boundPaper: BoundPaper?
        if book == .hanzi {
            let sheet = volume.boundSheet(vd)
            let curves = [-1,1].reduce(into: [Int:Data]()) { result,sign in
                result[sign] = ReadingFolioPaperCurl.targetData(sheet.mesh,source:sheet.data,reversed:sign<0,pageWidth:volume.pageWidth)
            }
            boundPaper = BoundPaper(mesh:sheet.mesh,data:sheet.data,curves:curves)
        } else { boundPaper = nil }
        var vertices: [String: Data] = [:], curves: [String: Data] = [:]
        for mesh in card.meshes { for back in [false, true] {
            let base = cardBase(mesh, data: cd, back: back, outwardBack: book.mirrorsLeftLayout)
            vertices[key(mesh.name, back: back)] = base
            if mesh.group == "occluder" { continue }
            let local = ReadingFolioVolumeAsset.Mesh(name: mesh.name, group: mesh.group, vertexOffset: 0,
                vertexCount: mesh.vertexCount, elements: mesh.elements)
            for sign in [-1, 1] {
                curves[key(mesh.name, back: back, curvature: sign)] = ReadingFolioPaperCurl.targetData(local, source: base, reversed: sign < 0, pageWidth: volume.pageWidth)
            }
        }}
        return Self(volume: volume, volumeData: vd, card: card, cardData: cd,
                    volumeImages: try images(volume.textures, v), cardImages: try images(card.textures, c),
                    paperCurves: paperCurves, cardVertices: vertices, cardCurves: curves, boundPaper: boundPaper)
    }
}
