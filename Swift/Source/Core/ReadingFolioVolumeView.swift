import UIKit
import SceneKit
import ImageIO

private final class ReadingFolioFirstFrame: NSObject, SCNSceneRendererDelegate {
    private let lock = NSLock()
    private var callback: (() -> Void)?
    func arm(_ callback: (() -> Void)?) { lock.lock(); self.callback = callback; lock.unlock() }
    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.lock(); let done = callback; callback = nil; lock.unlock()
        if let done { DispatchQueue.main.async(execute: done) }
    }
}

/// UIKit stays on the main thread; a private, unshared scene is assembled off-main.
final class ReadingFolioVolumeView: UIView {
    private let canvas = SCNView()
    private let rig: ReadingFolioVolumeScene
    private var active = false, animating = false
    private let firstFrame = ReadingFolioFirstFrame()
    private var warming = false, warmed = false, warmGeneration = 0
    private var onWarm: ((Bool) -> Void)?
    var readingPaper: UIImage? { rig.readingPaper }
    var estimatedResidentBytes: Int { rig.estimatedResidentBytes }
    static func studioEnvironment() -> UIImage { ReadingFolioVolumeScene.studioEnvironment() }
    init(rig: ReadingFolioVolumeScene) {
        precondition(Thread.isMainThread)
        self.rig = rig
        super.init(frame: .zero)
        backgroundColor = .clear; isOpaque = false; isUserInteractionEnabled = false; accessibilityElementsHidden = true
        canvas.backgroundColor = .clear; canvas.isOpaque = false; canvas.isUserInteractionEnabled = false
        canvas.antialiasingMode = .multisampling4X; canvas.preferredFramesPerSecond = 60
        canvas.autoenablesDefaultLighting = false; canvas.rendersContinuously = false; canvas.isPlaying = false
        canvas.scene = rig.scene; canvas.pointOfView = rig.camera; addSubview(canvas)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func prepare(completion: @escaping (Bool) -> Void) {
        canvas.prepare([rig.scene]) { success in DispatchQueue.main.async { completion(success) } }
    }
    /// Draw the real renderer while the parent is fully transparent. Do not start
    /// the visible opening clock until its first morph/depth/material pass completes.
    func warmFirstFrame(completion: @escaping (Bool) -> Void) {
        if warmed { completion(true); return }
        cancelWarmup(); warming = true; onWarm = completion
        let token = warmGeneration
        firstFrame.arm { [weak self] in self?.finishWarmup(token, success: true) }
        canvas.delegate = firstFrame
        var preview = ReadingFolioOpeningMotion(); preview.open(reduced: false); preview.advance(0.25)
        rig.pose(preview)
        canvas.isPlaying = true; canvas.rendersContinuously = true; canvas.setNeedsDisplay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.active else { return }; self.finishWarmup(token, success: false)
        }
    }
    private func finishWarmup(_ token: Int, success: Bool) {
        guard token == warmGeneration, warming else { return }
        let done = onWarm; cancelWarmup(); warmed = success
        resetForOpening(); done?(success)
    }
    func cancelWarmup() {
        warmGeneration += 1; warming = false; onWarm = nil
        firstFrame.arm(nil); canvas.delegate = nil
        canvas.isPlaying = false; canvas.rendersContinuously = false
    }
    override func layoutSubviews() {
        super.layoutSubviews(); canvas.frame = bounds
        updateCameraFraming()
        canvas.setNeedsDisplay()
    }
    private func updateCameraFraming() {
        let referenceHeight = bounds.height * 0.435
        rig.camera.camera?.orthographicScale = Double(max(0.235, 0.24 / max(0.5, bounds.width / max(1, referenceHeight)))) / 0.435 * (rig.pageWidth / 0.21) * rig.cameraFramingScale
    }
    func setActive(_ value: Bool) {
        active = value; canvas.isPlaying = value && (animating || warming); canvas.rendersContinuously = value && (animating || warming)
    }
    func resetForOpening() { rig.resetForOpening(); pose(.init()); setActive(false) }
    func containsCard(at point: CGPoint) -> Bool {
        canvas.hitTest(point, options: [.categoryBitMask: 2, .searchMode: SCNHitTestSearchMode.closest.rawValue]).contains {
            $0.node.categoryBitMask == 2
        }
    }
    func beginClosing(_ motion: ReadingFolioOpeningMotion) { rig.beginClosing(motion) }
    func cardFrame(spread: Int) -> CGRect? { rig.cardFrame(spread: spread, in: canvas) }
    func pose(_ motion: ReadingFolioOpeningMotion, card: ReadingFolioOpenCardMotion = .init()) {
        rig.pose(motion, card: card)
        updateCameraFraming()
        animating = motion.isAnimating || card.isAnimating; setActive(active); canvas.setNeedsDisplay()
    }
}

/// Built on the serial preparation queue and handed to UIKit once; never mutated concurrently.
final class ReadingFolioVolumeScene {
    let scene = SCNScene(), camera = SCNNode()
    private let root = SCNNode()
    private let left = SCNNode(), right = SCNNode(), moving = SCNNode(), prop = SCNNode()
    private var leftPaper: SCNNode!, rightPaper: SCNNode!, movingPaper: SCNNode!, reversePaper: SCNNode!
    private var riffles: [SCNNode] = []
    private var materials: [String: SCNMaterial] = [:], pageMaterials: [[SCNMaterial]] = []
    private var closingPose: ReadingFolioVolumePose?
    private let asset: ReadingFolioVolumeAsset, meshData: Data
    private let paperCurves: [Int: Data]
    private var vertexSlices: [String:Data] = [:]
    let cardResources: ReadingFolioCardResources
    private(set) var readingPaper: UIImage?
    private var cardLeft: ReadingFolioCardRig!, cardRight: ReadingFolioCardRig!
    private var cardMoving: [(ReadingFolioCardRig, Int, Bool)] = []
    private var cardRiffles: [ReadingFolioCardRig] = []
    private var boundLeaves: [SCNNode] = []
    private var leftSupport: [SCNNode] = [], rightSupport: [SCNNode] = []

    var pageWidth: Double { asset.pageWidth }
    var cameraFramingScale: Double { asset.book == .apod ? 1.16 : 1 }
    private(set) var estimatedResidentBytes = 0
    func resetForOpening() { closingPose = nil }
    init(prepared: ReadingFolioPreparedAssets, environment: UIImage) throws {
        // Conservative cache accounting: decoded CPU/GPU textures, curve/mesh buffers,
        // and per-renderer depth/MSAA/shadow storage. This is a budget, not measured RSS.
        let imagesBytes = Array(prepared.volumeImages.values) + Array(prepared.cardImages.values)
        let pixels = imagesBytes.reduce(0) { total, data in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = p[kCGImagePropertyPixelWidth] as? Int,
                  let h = p[kCGImagePropertyPixelHeight] as? Int else { return total + data.count * 8 }
            return total + w * h * 4
        }
        let curveBytes = (Array(prepared.paperCurves.values) + Array(prepared.cardVertices.values) + Array(prepared.cardCurves.values)).reduce(0) { $0 + $1.count }
        estimatedResidentBytes = pixels * 3 + (prepared.volumeData.count + prepared.cardData.count) * 3 + curveBytes * 2 + 64 * 1024 * 1024
        asset = prepared.volume; meshData = prepared.volumeData; paperCurves = prepared.paperCurves
        cardResources = try ReadingFolioCardResources(prepared: prepared)
        var images: [String: UIImage] = [:]
        for (name, data) in prepared.volumeImages {
            guard let image = UIImage(data: data) else {
                throw ReadingFolioVolumeAsset.fault("三维册页贴图校验失败：" + name)
            }
            images[name] = image
        }
        readingPaper = images["reading-paper.png"] ?? images["paper-blank.png"]
        scene.background.contents = UIColor.clear; scene.rootNode.addChildNode(root)
        for (name, definition) in asset.materials {
            let m = SCNMaterial(); m.name = name; m.lightingModel = .physicallyBased
            if let name = definition.texture, let image = images[name] { m.diffuse.contents = image }
            else {
                // Blender constants are linear; UIColor's component initializer is sRGB.
                func srgb(_ x: Double) -> CGFloat { CGFloat(x <= 0.0031308 ? x*12.92 : 1.055*pow(x, 1/2.4)-0.055) }
                m.diffuse.contents = UIColor(red: srgb(definition.color[0]), green: srgb(definition.color[1]), blue: srgb(definition.color[2]), alpha: 1)
            }
            m.roughness.contents = definition.roughness; m.metalness.contents = definition.metalness
            if let name = definition.roughnessTexture { m.roughness.contents = images[name] }
            if let name = definition.metalnessTexture { m.metalness.contents = images[name] }
            if let name = definition.normal { m.normal.contents = images[name]; m.normal.intensity = 0.75 }
            m.isDoubleSided = false; m.readsFromDepthBuffer = true; m.writesToDepthBuffer = true
            for p in [m.diffuse, m.normal, m.roughness, m.metalness] { p.minificationFilter = .linear; p.magnificationFilter = .linear; p.mipFilter = .linear; p.wrapS = .repeat; p.wrapT = .clamp }
            materials[name] = m
        }
        for half in 0...1 {
            let front = materials["paperFront"]!.copy() as! SCNMaterial
            front.diffuse.contents = images[half == 0 ? "paper-blank.png" : "paper-stamped.png"]
            let back = front.copy() as! SCNMaterial
            if asset.book?.mirrorsLeftLayout != true {
                var mirror = SCNMatrix4MakeScale(-1, 1, 1); mirror.m41 = 1
                back.diffuse.contentsTransform = mirror; back.normal.contentsTransform = mirror
            }
            pageMaterials.append([front, back])
        }
        let pageMesh = asset.meshes.first { $0.group == "paper" }!
        leftPaper = makeNode(pageMesh, reflected:asset.book?.mirrorsLeftLayout == true); rightPaper = makeNode(pageMesh); movingPaper = makeNode(pageMesh)
        let curled = makeCurlTarget(pageMesh, base: movingPaper.geometry!)
        let reverseCurled = makeCurlTarget(pageMesh, base: movingPaper.geometry!, reversed: true)
        func attachCurl(_ node: SCNNode, target: SCNGeometry) {
            let morpher = SCNMorpher(); morpher.calculationMode = .normalized
            morpher.unifiesNormals = false; morpher.targets = [target]; node.morpher = morpher
            let (a,b) = node.boundingBox, (c,d) = target.boundingBox
            node.boundingBox = (SCNVector3(min(a.x,c.x),min(a.y,c.y),min(a.z,c.z)),
                                SCNVector3(max(b.x,d.x),max(b.y,d.y),max(b.z,d.z)))
        }
        // Each curvature keeps one fixed target, including its normals/bounds.
        // The pose selects the sign; never retarget a live morpher between turns.
        attachCurl(movingPaper, target: curled)
        reversePaper = makeNode(pageMesh); attachCurl(reversePaper, target: reverseCurled)
        reversePaper.position.x = Float(asset.pageWidth / 2); reversePaper.isHidden = true
        moving.addChildNode(reversePaper)
        for (pivot, paper, side) in [(left, leftPaper!, Float(-1)), (right, rightPaper!, Float(1)), (moving, movingPaper!, Float(1))] {
            paper.position.x = side * Float(asset.pageWidth / 2); pivot.addChildNode(paper); root.addChildNode(pivot)
        }
        for mesh in asset.meshes where mesh.group == "support" {
            let a = makeNode(mesh, reflected:asset.book?.mirrorsLeftLayout == true), b = makeNode(mesh)
            a.position.x = -Float(asset.pageWidth / 2); b.position.x = Float(asset.pageWidth / 2)
            left.addChildNode(a); right.addChildNode(b)
            leftSupport.append(a); rightSupport.append(b)
        }
        for mesh in asset.meshes where mesh.group == "stamp" { prop.addChildNode(makeNode(mesh)) }
        root.addChildNode(prop)
        for _ in 0..<3 {
            let hinge = SCNNode(), paper = makeNode(pageMesh)
            attachCurl(paper, target: curled)
            paper.position.x = Float(asset.pageWidth / 2); hinge.addChildNode(paper); root.addChildNode(hinge); riffles.append(hinge)
            let cards = ReadingFolioCardRig(resources: cardResources, curvature: 1)
            cards.root.position.x = Float(asset.pageWidth / 2); hinge.addChildNode(cards.root); cardRiffles.append(cards)
        }
        if let bound = prepared.boundPaper {
            // Each leaf receives its permanent two-sided paper material exactly once.
            // After a turn it stays here, rather than handing its ink to a resting copy.
            pages(leftPaper,front:0,back:0); pages(rightPaper,front:0,back:0)
            for i in 0..<2 {
                let hinge = SCNNode(), paper = makeNode(bound.mesh,data:bound.data)
                let art = ReadingFolioBoundPaperPose.artwork[i]
                pages(paper,front:art.front,back:art.back)
                let positive = makeCurlTarget(bound.mesh,base:paper.geometry!,targetData:bound.curves[1])
                let negative = makeCurlTarget(bound.mesh,base:paper.geometry!,reversed:true,targetData:bound.curves[-1])
                let morpher = SCNMorpher(); morpher.calculationMode = .normalized
                morpher.unifiesNormals = false; morpher.targets = [positive,negative]; paper.morpher = morpher
                let (a,b)=paper.boundingBox,(c,d)=positive.boundingBox,(e,f)=negative.boundingBox
                paper.boundingBox=(SCNVector3(min(a.x,c.x,e.x),min(a.y,c.y,e.y),min(a.z,c.z,e.z)),
                                   SCNVector3(max(b.x,d.x,f.x),max(b.y,d.y,f.y),max(b.z,d.z,f.z)))
                paper.position.x=Float(asset.pageWidth/2);hinge.addChildNode(paper)
                root.addChildNode(hinge);boundLeaves.append(hinge)
            }
            for (i,hinge) in riffles.enumerated() { pages(hinge.childNodes[0],front:i == 1 ? 1 : 0,back:0) }
        }
        cardLeft = ReadingFolioCardRig(resources: cardResources, reflected:asset.book?.mirrorsLeftLayout == true)
        cardRight = ReadingFolioCardRig(resources: cardResources)
        cardLeft.root.position.x = -Float(asset.pageWidth / 2); left.addChildNode(cardLeft.root)
        cardRight.root.position.x = Float(asset.pageWidth / 2); right.addChildNode(cardRight.root)
        for sign in [-1, 1] { for back in [false, true] {
            let cards = ReadingFolioCardRig(resources: cardResources, curvature: sign, back: back)
            cards.root.position.x = Float(asset.pageWidth / 2); moving.addChildNode(cards.root)
            cardMoving.append((cards, sign, back))
        }}
        let c = SCNCamera(); c.usesOrthographicProjection = true; c.orthographicScale = 0.28
        c.zNear = 0.001; c.zFar = 4; c.wantsHDR = true; c.wantsExposureAdaptation = false
        c.exposureOffset = 0.35; c.bloomIntensity = 0; c.vignettingIntensity = 0
        camera.camera = c; camera.position = SCNVector3(-0.08, 0.65, 0.39)
        camera.look(at: SCNVector3(0, 0.015, 0)); scene.rootNode.addChildNode(camera)
        scene.lightingEnvironment.contents = environment; scene.lightingEnvironment.intensity = 1
        addLight(position: SCNVector3(-0.3, 0.6, 0.35), intensity: 650, color: UIColor(red: 1, green: 0.91, blue: 0.80, alpha: 1), shadow: true)
        addLight(position: SCNVector3(0.4, 0.35, -0.3), intensity: 180, color: UIColor(red: 0.75, green: 0.84, blue: 1, alpha: 1), shadow: false)
    }
    private func makeNode(_ mesh: ReadingFolioVolumeAsset.Mesh, data: Data? = nil, reflected: Bool = false) -> SCNNode {
        let meshData = data ?? self.meshData
        let key = "\(mesh.name)/\(mesh.vertexOffset)/\(mesh.vertexCount)/\(data == nil)/\(reflected)"
        let vertices:Data
        if let cached = vertexSlices[key] { vertices = cached }
        else {
            let base = meshData.subdata(in:mesh.vertexOffset..<(mesh.vertexOffset+mesh.vertexCount*32))
            vertices = reflected ? ReadingFolioPreparedAssets.reflectedX(base) : base
            vertexSlices[key] = vertices
        }
        func source(_ semantic: SCNGeometrySource.Semantic, _ components: Int, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: vertices, semantic: semantic, vectorCount: mesh.vertexCount, usesFloatComponents: true,
                              componentsPerVector: components, bytesPerComponent: 4, dataOffset: offset, dataStride: 32)
        }
        let elements = mesh.elements.map { element in
            let indices = meshData.subdata(in: element.offset..<(element.offset + element.indexCount * 4))
            return SCNGeometryElement(data: reflected ? ReadingFolioPreparedAssets.reversedWinding(indices) : indices,
                               primitiveType: .triangles, primitiveCount: element.indexCount / 3, bytesPerIndex: 4)
        }
        let geometry = SCNGeometry(sources: [source(.vertex, 3, 0), source(.normal, 3, 12), source(.texcoord, 2, 24)], elements: elements)
        geometry.materials = mesh.elements.map { materials[$0.material]! }
        let node = SCNNode(geometry: geometry); node.name = mesh.name; node.castsShadow = true
        return node
    }
    private func makeCurlTarget(_ mesh: ReadingFolioVolumeAsset.Mesh, base: SCNGeometry, reversed: Bool = false, targetData: Data? = nil) -> SCNGeometry {
        let data = targetData ?? paperCurves[reversed ? -1 : 1]!
        func source(_ semantic: SCNGeometrySource.Semantic, _ n: Int, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(data:data,semantic:semantic,vectorCount:mesh.vertexCount,usesFloatComponents:true,
                              componentsPerVector:n,bytesPerComponent:4,dataOffset:offset,dataStride:32)
        }
        let geometry = SCNGeometry(sources:[source(.vertex,3,0),source(.normal,3,12),source(.texcoord,2,24)],elements:base.elements)
        geometry.name = reversed ? "Native negative curl" : "Native positive curl"; geometry.materials = base.materials
        return geometry
    }
    private func curl(_ node: SCNNode, amount: Double) {
        node.morpher?.setWeight(CGFloat(abs(amount)), forTargetAt: 0)
    }
    private weak var pageLight: SCNLight?
    private var paperBindings: [ObjectIdentifier: Int] = [:]
    private func pages(_ node: SCNNode, front: Int, back: Int) {
        guard let geometry = node.geometry else { return }
        let stamped = asset.book?.usesStampedNativePage == true
        let frontIndex = stamped && front == 1 ? 1 : 0
        let backIndex = stamped && back == 1 ? 1 : 0
        let key = ObjectIdentifier(geometry)
        let binding = frontIndex * 2 + backIndex
        guard paperBindings[key] != binding else { return }
        paperBindings[key] = binding
        let mesh = asset.meshes.first { $0.group == "paper" }!
        geometry.materials = mesh.elements.map {
            // The card is now independent geometry. Do not leave a second painted card underneath it.
            $0.material == "paperFront" ? pageMaterials[frontIndex][0] : $0.material == "paperBack" ? pageMaterials[backIndex][1] : materials[$0.material]!
        }
    }
    func beginClosing(_ motion: ReadingFolioOpeningMotion) {
        guard motion.phase != .closing else { return }
        closingPose = ReadingFolioVolumePose.sample(motion, pageWidth: asset.pageWidth, stampClearance: asset.book?.stampClearance ?? 0)
    }
    func cardFrame(spread: Int, in renderer: SCNSceneRenderer) -> CGRect? {
        (spread == 2 ? cardLeft : cardRight)?.projectedCard(in: renderer)
    }
    func pose(_ motion: ReadingFolioOpeningMotion, card: ReadingFolioOpenCardMotion = .init()) {
        let a = Float(motion.amount), p = ReadingFolioVolumePose.sample(motion, closing: closingPose, pageWidth: asset.pageWidth, stampClearance: asset.book?.stampClearance ?? 0)
        SCNTransaction.begin(); SCNTransaction.animationDuration = 0; SCNTransaction.disableActions = true
        // Let the shadow soften as the moving sheet separates from the stack.
        // Use the book's existing shadow map, including when closing mid-turn.
        let radius = 5.25 + CGFloat(sin(motion.turn * .pi)) * 2.25
        if pageLight?.shadowRadius != radius { pageLight?.shadowRadius = radius }
        left.eulerAngles.z = Float(p.left); right.eulerAngles.z = Float(p.right)
        if boundLeaves.isEmpty {
            pages(leftPaper,front:p.leftArt,back:0); pages(rightPaper,front:p.rightArt,back:0)
        } else {
            let bound = ReadingFolioBoundPaperPose.sample(motion,pose:p)
            leftPaper.position.y=Float(bound.leftBase);rightPaper.position.y=Float(bound.rightBase)
            // The covered paper and its backing are one stack. Lowering only the
            // printed skin would let the unprinted support leaves poke through it.
            for node in leftSupport { node.position.y=Float(bound.leftBase) }
            for node in rightSupport { node.position.y=Float(bound.rightBase) }
            for (node,sheet) in zip(boundLeaves,bound.sheets) {
                node.position=SCNVector3(sheet.x,sheet.y,0);node.eulerAngles.z=Float(sheet.angle)
                let morpher=node.childNodes[0].morpher
                morpher?.setWeight(CGFloat(max(0,sheet.curl)),forTargetAt:0)
                morpher?.setWeight(CGFloat(max(0,-sheet.curl)),forTargetAt:1)
            }
        }
        cardLeft.root.isHidden = p.leftArt != 1; cardRight.root.isHidden = p.rightArt != 1
        cardLeft.slide(motion.spread == 2 ? card : .init())
        cardRight.slide(motion.spread == 0 ? card : .init())
        moving.isHidden = !p.moving.visible
        moving.eulerAngles.z = Float(p.moving.angle); moving.position.y = Float(p.moving.height)
        movingPaper.isHidden = !boundLeaves.isEmpty || p.moving.curl.sign == .minus
        reversePaper.isHidden = !boundLeaves.isEmpty || !movingPaper.isHidden
        curl(movingPaper, amount: p.moving.curl)
        curl(reversePaper, amount: p.moving.curl)
        if boundLeaves.isEmpty {
            pages(movingPaper,front:p.moving.front,back:p.moving.back)
            pages(reversePaper,front:p.moving.front,back:p.moving.back)
        }
        for (cards, sign, back) in cardMoving {
            cards.root.isHidden = !p.moving.visible || (sign < 0) != (p.moving.curl < 0) || (back ? p.moving.back : p.moving.front) != 1
            cards.curl(p.moving.curl)
        }
        for (index, hinge) in riffles.enumerated() {
            guard index < p.riffles.count else { hinge.isHidden = true; continue }
            let leaf = p.riffles[index]
            hinge.isHidden = !leaf.visible; hinge.eulerAngles.z = Float(leaf.angle); hinge.position.y = Float(leaf.height)
            curl(hinge.childNodes[0], amount: leaf.curl)
            if boundLeaves.isEmpty { pages(hinge.childNodes[0],front:leaf.front,back:leaf.back) }
            cardRiffles[index].root.isHidden = !leaf.visible || leaf.front != 1
            cardRiffles[index].curl(leaf.curl)
        }
        prop.eulerAngles.z = Float(p.stamp.angle)
        prop.position = SCNVector3(p.stamp.x, p.stamp.y, p.stamp.z)
        prop.opacity = p.stamp.opacity
        let scale = 0.82+0.18*a; root.scale = SCNVector3(scale, scale, scale)
        // Extraction moves only the card assembly; keep the open book and camera fixed.
        root.position.y = -0.025*(1-a)
        SCNTransaction.commit()
    }
    private func addLight(position: SCNVector3, intensity: CGFloat, color: UIColor, shadow: Bool) {
        let node = SCNNode(), light = SCNLight(); node.light = light
        light.type = .directional; light.intensity = intensity; light.color = color
        if shadow { pageLight = light }
        light.castsShadow = shadow; light.shadowMode = .forward; light.shadowRadius = 6
        light.shadowMapSize = CGSize(width: 2048, height: 2048); light.shadowSampleCount = 16
        light.shadowBias = 0.1; light.orthographicScale = 0.4; light.zNear = 0.001; light.zFar = 2
        light.shadowColor = UIColor.black.withAlphaComponent(0.4)
        node.position = position; node.look(at: SCNVector3Zero); scene.rootNode.addChildNode(node)
    }
    static func studioEnvironment() -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: format).image { context in
            let c = context.cgContext
            UIColor(red: 0.45, green: 0.46, blue: 0.48, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 512, height: 256))
            let colors = [UIColor(white: 0.95, alpha: 1).cgColor, UIColor(white: 0.55, alpha: 0.8).cgColor, UIColor.clear.cgColor]
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.4, 1])!
            for point in [CGPoint(x: 135, y: 65), CGPoint(x: 380, y: 95)] {
                c.drawRadialGradient(g, startCenter: point, startRadius: 0, endCenter: point, endRadius: 90, options: [])
            }
        }
    }
}
