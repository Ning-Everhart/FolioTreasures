import UIKit
import SceneKit

final class ReadingFolioCardResources {
    let asset: ReadingFolioCardAsset
    private let data: Data
    private let vertices: [String: Data], curves: [String: Data]
    private var materials: [String:SCNMaterial] = [:]
    private var geometries: [String:SCNGeometry] = [:], targets: [String:SCNGeometry] = [:]
    init(prepared: ReadingFolioPreparedAssets) throws {
        asset = prepared.card; data = prepared.cardData
        vertices = prepared.cardVertices; curves = prepared.cardCurves
        var images:[String:UIImage]=[:]
        for (name,bytes) in prepared.cardImages {
            guard let image=UIImage(data:bytes) else { throw ReadingFolioVolumeAsset.fault("卡片材质解码失败") }
            images[name]=image
        }
        for (name,d) in asset.materials {
            let m=SCNMaterial();m.name=name;m.lightingModel = .physicallyBased
            func srgb(_ x:Double)->CGFloat { CGFloat(x<=0.0031308 ? x*12.92:1.055*pow(x,1/2.4)-0.055) }
            m.diffuse.contents=d.texture.flatMap { images[$0] } ?? UIColor(red:srgb(d.color[0]),green:srgb(d.color[1]),blue:srgb(d.color[2]),alpha:1)
            m.roughness.contents=d.roughness;m.metalness.contents=d.metalness
            if let image=d.roughnessTexture.flatMap({images[$0]}) { m.roughness.contents=image }
            if let image=d.metalnessTexture.flatMap({images[$0]}) { m.metalness.contents=image }
            if let image=d.normal.flatMap({images[$0]}) { m.normal.contents=image;m.normal.intensity=0.75 }
            m.isDoubleSided=false;m.readsFromDepthBuffer=true;m.writesToDepthBuffer=true
            for p in [m.diffuse,m.normal,m.roughness,m.metalness] { p.minificationFilter = .linear;p.magnificationFilter = .linear;p.mipFilter = .linear;p.wrapS = .clamp;p.wrapT = .clamp }
            if name=="occluder" { m.colorBufferWriteMask=[];m.isDoubleSided=true;m.lightingModel = .constant }
            materials[name]=m
        }
    }
    private func bytes(_ mesh:ReadingFolioVolumeAsset.Mesh,back:Bool)->Data {
        vertices[ReadingFolioPreparedAssets.key(mesh.name, back: back)]!
    }
    private func geometry(_ mesh:ReadingFolioVolumeAsset.Mesh,back:Bool,curvature:Int,reflected:Bool)->(SCNGeometry,SCNGeometry?) {
        let key=mesh.name+"/\(back)/\(curvature)/\(reflected)"
        if let g=geometries[key] { return (g,targets[key]) }
        let rawBase=bytes(mesh,back:back)
        let base=reflected ? ReadingFolioPreparedAssets.reflectedX(rawBase) : rawBase
        func build(_ bytes:Data,elements:[SCNGeometryElement])->SCNGeometry {
            func source(_ semantic:SCNGeometrySource.Semantic,_ n:Int,_ offset:Int)->SCNGeometrySource {
                SCNGeometrySource(data:bytes,semantic:semantic,vectorCount:mesh.vertexCount,usesFloatComponents:true,
                    componentsPerVector:n,bytesPerComponent:4,dataOffset:offset,dataStride:32)
            }
            return SCNGeometry(sources:[source(.vertex,3,0),source(.normal,3,12),source(.texcoord,2,24)],elements:elements)
        }
        let reverse = reflected != (back && asset.book?.mirrorsLeftLayout == true)
        let es=mesh.elements.map { e in
            let indices=data.subdata(in:e.offset..<(e.offset+e.indexCount*4))
            return SCNGeometryElement(data:reverse ? ReadingFolioPreparedAssets.reversedWinding(indices) : indices,primitiveType:.triangles,primitiveCount:e.indexCount/3,bytesPerIndex:4)
        }
        let g=build(base,elements:es)
        g.materials=mesh.elements.map { element in
            let original=materials[element.material]!
            // Mirroring the layout keeps the hanging tag at the outer edge, while
            // the museum picture keeps its original left/right orientation.
            guard asset.book == .rijksmuseum, mesh.group == "card", element.material == "card",
                  reflected != back else { return original }
            let material=original.copy() as! SCNMaterial
            var mirror=SCNMatrix4MakeScale(-1,1,1);mirror.m41=1
            material.diffuse.contentsTransform=mirror;material.normal.contentsTransform=mirror
            return material
        }
        geometries[key]=g
        if curvature != 0 {
            let rawTarget=curves[ReadingFolioPreparedAssets.key(mesh.name, back: back, curvature: curvature)]!
            let target=build(reflected ? ReadingFolioPreparedAssets.reflectedX(rawTarget) : rawTarget,elements:es)
            target.materials=g.materials;targets[key]=target
        }
        return (g,targets[key])
    }
    func node(_ mesh:ReadingFolioVolumeAsset.Mesh,back:Bool=false,curvature:Int=0,reflected:Bool=false)->SCNNode {
        let (g,target)=geometry(mesh,back:back,curvature:curvature,reflected:reflected)
        let node=SCNNode(geometry:g);node.name=mesh.name;node.castsShadow=mesh.group != "occluder"
        node.categoryBitMask = ["card","carrier","tag","charm","tassel"].contains(mesh.group) ? 2:1
        if let target {
            let m=SCNMorpher();m.calculationMode = .normalized;m.unifiesNormals=false;m.targets=[target];node.morpher=m
            let (a,b)=node.boundingBox,(c,d)=target.boundingBox
            node.boundingBox=(SCNVector3(min(a.x,c.x),min(a.y,c.y),min(a.z,c.z)),SCNVector3(max(b.x,d.x),max(b.y,d.y),max(b.z,d.z)))
        }
        return node
    }
}

final class ReadingFolioCardRig {
    let root=SCNNode()
    private let book: ReadingFolioNativeBook
    private let reflection: Double
    private let carried=SCNNode()
    private var cardNode: SCNNode?
    private let tag=SCNNode(),charm=SCNNode(),tassel=SCNNode()
    private var meshes:[SCNNode]=[]
    private var mounts: [(node: SCNNode, angle: Double)] = []
    init(resources:ReadingFolioCardResources,curvature:Int=0,back:Bool=false,carriedOnly:Bool=false,reflected:Bool=false) {
        book = resources.asset.book ?? .aic
        reflection = reflected ? -1 : 1
        root.name="\(resources.asset.book?.rawValue ?? "unknown") independent card assembly"
        root.addChildNode(carried)
        // Native meshes keep their world placement; pivot matrices only introduce motion later.
        func pivot(_ node:SCNNode,_ values:[Double]) { node.pivot=SCNMatrix4MakeTranslation(Float(values[0]*reflection),Float(values[1]),Float(values[2]));node.position=SCNVector3(values[0]*reflection,values[1],values[2]) }
        if curvature==0 && !back {
            pivot(tag,resources.asset.joint)
            pivot(charm,resources.asset.pendantJoint ?? (book.pendantUsesUpperTagEyelet ? resources.asset.joint : book.pendantFollowsTag ? resources.asset.tasselJoint : resources.asset.joint))
            pivot(tassel,resources.asset.tasselJoint);carried.addChildNode(tag)
            // Met's chain starts at the lower tag eyelet; it follows that tag before swaying.
            if book.pendantFollowsTag { tag.addChildNode(charm) } else { carried.addChildNode(charm) }
            // The travel tassel is tied to the carrier, not to the little envelope.
            if book == .wiktionary { carried.addChildNode(tassel) } else { charm.addChildNode(tassel) }
        }
        for mesh in resources.asset.meshes where mesh.group != "occluder" && (!carriedOnly || !["pocket", "mount"].contains(mesh.group)) {
            let node=resources.node(mesh,back:back,curvature:curvature,reflected:reflected);meshes.append(node)
            if mesh.group == "card" { cardNode = node }
            if curvature==0 && !back {
                switch mesh.group {
                case "tag":tag.addChildNode(node)
                case "charm":charm.addChildNode(node)
                case "tassel":tassel.addChildNode(node)
                case "mount":
                    if let mount = resources.asset.mounts?[mesh.name] {
                        pivot(node, mount.pivot); mounts.append((node, mount.openingRadians))
                    }
                    root.addChildNode(node)
                case "pocket":root.addChildNode(node)
                default:carried.addChildNode(node)
                }
            } else { root.addChildNode(node) }
        }
    }
    func curl(_ value:Double) { for node in meshes { node.morpher?.setWeight(CGFloat(abs(value)),forTargetAt:0) } }
    func slide(_ motion: ReadingFolioOpenCardMotion) {
        let release = book.mountOpening(motion.lift)
        for mount in mounts { mount.node.eulerAngles.x = Float(mount.angle * release) }
        let offset=book.cardOffset(motion.lift)
        carried.position = SCNVector3(Float(reflection*offset.x),Float(offset.y),Float(offset.z))
        if book == .apod {
            tag.eulerAngles.y=Float(reflection*book.cardTagYaw(motion.lift));tag.eulerAngles.x=0
            charm.eulerAngles.y=0;tassel.eulerAngles.y=0
            return
        }
        let s = motion.swings
        tag.eulerAngles.y = Float(s.tag*reflection); tag.eulerAngles.x = Float(s.tag * 0.25)
        charm.eulerAngles.y = Float(s.charm*reflection); tassel.eulerAngles.y = Float(s.tassel*reflection)
    }
    func projectedCard(in renderer: SCNSceneRenderer) -> CGRect? {
        guard let cardNode else { return nil }
        let (a, b) = cardNode.boundingBox
        let points = [SCNVector3(a.x,a.y,a.z), SCNVector3(b.x,a.y,a.z),
                      SCNVector3(a.x,b.y,b.z), SCNVector3(b.x,b.y,b.z)].map {
            renderer.projectPoint(cardNode.convertPosition($0, to: nil))
        }
        let x = points.map { CGFloat($0.x) }, y = points.map { CGFloat($0.y) }
        return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
    }
}

final class ReadingFolioCardReadingView: UIView {
    private let paper = UIImageView(), emblem = UIImageView(), scroll = UIScrollView(), stack = UIStackView()
    private var readingFrame: CGRect = .zero
    private var hasWideOakBorder = false
    private var hasBambooBorder = false
    private var hasLunarBorder = false
    private var hasGalleryBorder = false
    private static let emblemCache = NSCache<NSString, UIImage>()
    private static func emblemImage(_ spec: ReadingFolioReadingEmblem) -> UIImage? {
        let key = spec.book.rawValue as NSString
        if let image = emblemCache.object(forKey: key) { return image }
        guard let atlas = ReadingFolioArtwork.asset(spec.artwork)?.cgImage else { return nil }
        let r = spec.crop
        let rect = CGRect(x: r.minX * CGFloat(atlas.width), y: r.minY * CGFloat(atlas.height),
                          width: r.width * CGFloat(atlas.width), height: r.height * CGFloat(atlas.height)).integral
        guard let ink = atlas.cropping(to: rect) else { return nil }
        let width = ink.width, height = ink.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let decoded = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(ink, in: CGRect(x: 0, y: 0, width: width, height: height)); return true
        }
        guard decoded else { return nil }
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let inside = spec.includesInkPixel(x: (i/4)%width, y: (i/4)/width, width: width, height: height)
            let alpha: UInt8 = inside ? spec.inkAlpha(red: pixels[i], green: pixels[i+1], blue: pixels[i+2], alpha: pixels[i+3]) : 0
            pixels[i] = 0; pixels[i+1] = 0; pixels[i+2] = 0; pixels[i+3] = alpha
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let image = UIImage(cgImage: cg).withRenderingMode(.alwaysTemplate)
        emblemCache.setObject(image, forKey: key, cost: pixels.count)
        return image
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true; backgroundColor = .clear
        layer.shadowColor = UIColor.black.cgColor; layer.shadowOpacity = 0.55
        layer.shadowRadius = 16; layer.shadowOffset = CGSize(width: 0, height: 7)
        paper.contentMode = .scaleToFill; paper.isUserInteractionEnabled = false
        emblem.contentMode = .scaleAspectFit; emblem.isUserInteractionEnabled = false
        emblem.isAccessibilityElement = false; emblem.accessibilityElementsHidden = true
        // Fixed paper decoration behind scrolling text, never a new hit target or content block.
        addSubview(paper); addSubview(emblem); addSubview(scroll); scroll.addSubview(stack)
        scroll.alwaysBounceVertical = true
        stack.axis = .vertical; stack.spacing = 18; stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(source: ReadingFolioSource, card: ReadingFolioCard, image: UIImage?) {
        paper.image = image
        hasWideOakBorder = source.id == "wgd"; hasBambooBorder = source.id == "hanzi"
        hasLunarBorder = source.id == "apod"; hasGalleryBorder = source.id == "rijksmuseum"; setNeedsLayout()
        let mark = ReadingFolioReadingEmblem.source(source.id)
        emblem.image = mark.flatMap { Self.emblemImage($0) }
        emblem.tintColor = mark.map { ReadingFolioArtwork.color($0.color) } ?? .clear
        for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
        let tint = ReadingFolioArtwork.color(source.color)
        func label(_ text: String, size: CGFloat, heading: Bool = false, muted: Bool = false) {
            let l = UILabel(); l.text = text; l.numberOfLines = 0
            l.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: ReadingFolioArtwork.font(size))
            l.adjustsFontForContentSizeCategory = true
            l.textColor = muted ? tint : ReadingFolioArtwork.ink
            if heading { l.accessibilityTraits = .header }
            stack.addArrangedSubview(l)
        }
        label(source.title + " · 第\(card.page)页", size: 12, muted: true)
        label(card.title, size: 23, heading: true)
        label(card.body, size: 16)
        scroll.setContentOffset(.zero, animated: false)
    }
    override func layoutSubviews() {
        super.layoutSubviews(); paper.frame = bounds
        let side = min(bounds.width * 0.73, bounds.height * 0.46)
        emblem.frame = CGRect(x: (bounds.width-side)/2, y: bounds.height*0.60-side/2, width: side, height: side)
        if !readingFrame.isEmpty {
            if hasGalleryBorder {
                let target = readingFrame
                scroll.frame = CGRect(x:target.minX + target.width*0.18 - frame.minX,
                                      y:target.minY + target.height*0.19 - frame.minY,
                                      width:target.width*0.64,height:target.height*0.60)
            } else if hasLunarBorder {
                let target = readingFrame
                scroll.frame = CGRect(x:target.minX + target.width*0.15 - frame.minX,
                                      y:target.minY + target.height*0.14 - frame.minY,
                                      width:target.width*0.72,height:target.height*0.60)
            } else if hasBambooBorder {
                // Keep the left ink-bamboo and lower landscape clear; text remains
                // anchored to the final paper frame during its in-place reveal.
                let target = readingFrame
                scroll.frame = CGRect(x: target.minX + target.width * 0.38 - frame.minX,
                                      y: target.minY + target.height * 0.15 - frame.minY,
                                      width: target.width * 0.54, height: target.height * 0.56)
            } else if hasWideOakBorder {
                // Reserve this source's wide left bough and upper/lower oak sprays.
                // Like the common layout, use the FINAL paper rect throughout reveal:
                // the text never travels or reflows with the expanding paper.
                let target = readingFrame
                scroll.frame = CGRect(x: target.minX + target.width * 0.27 - frame.minX,
                                      y: target.minY + target.height * 0.20 - frame.minY,
                                      width: target.width * 0.65, height: target.height * 0.57)
            } else {
                scroll.frame = ReadingFolioReadingLayout.textFrame(paper: frame, target: readingFrame)
            }
        }
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
    }
    func pose(_ motion: ReadingFolioOpenCardMotion, from: CGRect, to: CGRect) {
        let expansion = motion.expansion
        if readingFrame != to { readingFrame = to; setNeedsLayout() }
        emblem.alpha = CGFloat(ReadingFolioReadingEmblem.opacity(expansion: expansion))
        scroll.alpha = CGFloat(motion.inkOpacity)
        isUserInteractionEnabled = motion.phase == .reading
        accessibilityElementsHidden = motion.phase != .reading
        guard expansion > 0 else { isHidden = true; return }
        let t = CGFloat(expansion)
        frame = CGRect(x: from.minX + (to.minX - from.minX) * t,
                       y: from.minY + (to.minY - from.minY) * t,
                       width: from.width + (to.width - from.width) * t,
                       height: from.height + (to.height - from.height) * t)
        alpha = CGFloat(min(1, expansion * 4))
        isHidden = false
    }
}
