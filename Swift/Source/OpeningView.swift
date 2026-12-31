import UIKit

private final class ReadingFolioAccessibleBook: UIView {
    var step: ((Int) -> Void)?
    var activate: (() -> Bool)?
    override func accessibilityIncrement() { step?(1) }
    override func accessibilityDecrement() { step?(-1) }
    override func accessibilityActivate() -> Bool { activate?() ?? false }
}

private final class ReadingFolioOpeningTarget: NSObject {
    weak var view: ReadingFolioOpeningView?
    @objc func tick(_ link: CADisplayLink) { view?.tick(link) }
}

/// Finite 2.5D opening/turning. Full original cover art returns unchanged on close.
final class ReadingFolioOpeningView: UIView {
    var onClose: (() -> Void)?
    var onProgress: (() -> Void)?
    private var motion = ReadingFolioOpeningMotion()
    private var source: ReadingFolioSource?
    private var volume: ReadingFolioVolumeView?
    private var cachedVolumes: [ReadingFolioNativeBook: ReadingFolioVolumeView] = [:]
    private var cacheRecency: [ReadingFolioNativeBook] = []
    private static let cacheCountLimit = 1, cacheByteLimit = 480 * 1024 * 1024
    private var warmup: DispatchWorkItem?
    private var warmupBook: ReadingFolioNativeBook?
    private lazy var studio = ReadingFolioVolumeScene.studioEnvironment()
    private var preparing: Set<ReadingFolioNativeBook> = []
    private var preparationGeneration = 0
    private var preparationWork: Progress?
    private var awaitingVolume = false, pendingClose = false
    private var preparationErrors: [ReadingFolioNativeBook: String] = [:]
    private let preparationQueue = DispatchQueue(label: "ReadingFolio.native-preparation", qos: .userInitiated)
    private var nativeBook: ReadingFolioNativeBook? { source.flatMap { ReadingFolioNativeBook(rawValue: $0.id) } }
    private var cardMotion = ReadingFolioOpenCardMotion()
    private let reading = ReadingFolioCardReadingView()
    private let cardAccess = ReadingFolioAccessibleBook()
    private let dim = UIView(), scene = UIView()
    private let pageLabel = UILabel(), note = UILabel()
    private let previous = UIButton(type: .system), nextPage = UIButton(type: .system), closeButton = UIButton(type: .system)
    private let target = ReadingFolioOpeningTarget()
    private var link: CADisplayLink?, frameClock = ReadingFolioOpeningClock()
    private var active = false, lastLabel = ""
    private var learnedExtraction = Set<String>()
    private var showingInstructions = false
    private var reduced: Bool { UIAccessibility.isReduceMotionEnabled }
    var isPresented: Bool { !isHidden }
    var appearance: ReadingFolioOpeningAppearance { motion.appearance }
    var holdsCardPreview: Bool { cardMotion.holdsPreview }
    var isPreparing: Bool { awaitingVolume }
    var hasPreparationError: Bool { awaitingVolume && nativeBook.flatMap { preparationErrors[$0] } != nil }
    override init(frame: CGRect) {
        super.init(frame: frame)
        target.view = self; isHidden = true; backgroundColor = .clear
        accessibilityViewIsModal = true
        dim.backgroundColor = UIColor(red: 0.025, green: 0.035, blue: 0.055, alpha: 0.62)
        dim.isUserInteractionEnabled = false; addSubview(dim)
        // Flatten the 3D book scene before compositing the 2D HUD, never depth-sort
        // its pages/shadows together with UILabel and UIButton backing layers.
        scene.isOpaque = false; scene.backgroundColor = .clear
        scene.isUserInteractionEnabled = false; addSubview(scene)
        cardAccess.isUserInteractionEnabled = false
        cardAccess.accessibilityLabel = "夹页卡片"
        cardAccess.accessibilityHint = "双击让卡片从摊开的册页中滑出，再次双击展开试阅。"
        cardAccess.accessibilityTraits = .button
        cardAccess.activate = { [weak self] in self?.beginCardPreview() ?? false }
        addSubview(cardAccess)
        addSubview(reading)
        for label in [pageLabel, note] {
            label.textAlignment = .center; label.numberOfLines = 0
            label.textColor = ReadingFolioArtwork.paper
            label.layer.shadowColor = UIColor.black.cgColor; label.layer.shadowOpacity = 0.85
            label.layer.shadowRadius = 4; label.layer.shadowOffset = CGSize(width: 0, height: 1)
            addSubview(label)
        }
        pageLabel.font = ReadingFolioArtwork.font(14)
        note.font = ReadingFolioArtwork.font(12)
        note.isUserInteractionEnabled = true
        note.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleInstructions)))
        previous.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        nextPage.setImage(UIImage(systemName: "chevron.right"), for: .normal)
        previous.accessibilityLabel = "上一页"; nextPage.accessibilityLabel = "下一页"
        previous.addAction(UIAction { [weak self] _ in self?.move(-1) }, for: .touchUpInside)
        nextPage.addAction(UIAction { [weak self] _ in self?.move(1) }, for: .touchUpInside)
        closeButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if cardMotion.showsReading { collapseCard() }
            else if cardMotion.canReturn { putBackCard() } else { close() }
        }, for: .touchUpInside)
        closeButton.titleLabel?.font = ReadingFolioArtwork.font(16)
        for button in [previous, nextPage, closeButton] {
            button.tintColor = ReadingFolioArtwork.paper
            button.backgroundColor = UIColor.black.withAlphaComponent(0.25)
            button.layer.cornerRadius = 22; button.layer.borderWidth = 0.7
            button.layer.borderColor = ReadingFolioArtwork.gold.withAlphaComponent(0.45).cgColor
            addSubview(button)
        }
        let left = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:))); left.direction = .left
        let right = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:))); right.direction = .right
        addGestureRecognizer(left); addGestureRecognizer(right)
        let cardTap = UITapGestureRecognizer(target: self, action: #selector(tappedCard(_:)))
        cardTap.cancelsTouchesInView = false
        cardTap.require(toFail: left); cardTap.require(toFail: right); addGestureRecognizer(cardTap)
        for name in [UIApplication.willResignActiveNotification, UIApplication.didBecomeActiveNotification,
                     UIApplication.didEnterBackgroundNotification, UIApplication.didReceiveMemoryWarningNotification,
                     UIAccessibility.reduceMotionStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(environment(_:)), name: name, object: nil)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { stop(); NotificationCenter.default.removeObserver(self) }
    override func didMoveToWindow() { super.didMoveToWindow(); clock() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        dim.frame = bounds; scene.frame = bounds
        let halfSpan = min(129, w/2 - 15)
        previous.frame = CGRect(x: w/2 - halfSpan, y: h * 0.74, width: 44, height: 44)
        nextPage.frame = CGRect(x: w/2 + halfSpan - 44, y: h * 0.74, width: 44, height: 44)
        pageLabel.frame = CGRect(x: w/2 - halfSpan + 45, y: h * 0.74, width: 2 * halfSpan - 90, height: 44)
        closeButton.frame = CGRect(x: (w - 144) / 2, y: h * 0.82, width: 144, height: 44)
        note.frame = CGRect(x: 18, y: min(h * 0.89, h - safeAreaInsets.bottom - 44), width: w - 36, height: 42)
        render()
    }
    func setActive(_ value: Bool) {
        active = value; frameClock.reset()
        if !value { discardInactiveVolumes() }
        if value, awaitingVolume, isPresented, let book = nativeBook, let ready = cachedVolumes[book] {
            showPreparedVolume(ready, book: book)
        }
        render(); clock()
    }
    /// Prepare only the selected volume after the selection settles.
    func prewarm(source: ReadingFolioSource) {
        let book = ReadingFolioNativeBook(rawValue: source.id)
        guard warmupBook != book else { return }
        warmup?.cancel(); warmupBook = book
        guard let book, active, !isPresented, cachedVolumes[book] == nil else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.active, !self.isPresented, self.warmupBook == book else { return }
            self.prepare(book)
        }
        warmup = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: task)
    }
    private func remember(_ book: ReadingFolioNativeBook) {
        cacheRecency.removeAll { $0 == book }; cacheRecency.append(book)
    }
    private func evict(_ book: ReadingFolioNativeBook) {
        cachedVolumes.removeValue(forKey: book)?.setActive(false)
        cacheRecency.removeAll { $0 == book }
    }
    private func discardInactiveVolumes() {
        warmup?.cancel(); warmup = nil; warmupBook = nil
        let keep = isPresented ? nativeBook : nil
        for book in Array(cachedVolumes.keys) where book != keep { evict(book) }
        if !isPresented { preparationWork?.cancel(); preparationGeneration += 1; preparing.removeAll() }
    }
    private func prepare(_ book: ReadingFolioNativeBook) {
        guard cachedVolumes[book] == nil, !preparing.contains(book) else { return }
        let folder = ReadingFolioArtwork.folder
        guard FileManager.default.fileExists(atPath: folder.path) else {
            preparationErrors[book] = "册页资源缺失，请返回后重试。"; return
        }
        // Reserve a slot before constructing another renderer, bounding transient residency too.
        while cachedVolumes.count >= Self.cacheCountLimit, let oldest = cacheRecency.first { evict(oldest) }
        preparationGeneration += 1; preparing.removeAll()
        preparationWork?.cancel()
        let work = Progress(totalUnitCount: 1); preparationWork = work
        preparing.insert(book); preparationErrors[book] = nil
        let token = preparationGeneration
        let environment = studio
        preparationQueue.async { [weak self] in
            guard !work.isCancelled else { return }
            let result = autoreleasepool { Result {
                let assets = try ReadingFolioPreparedAssets.load(folder: folder, book: book)
                guard !work.isCancelled else { throw CocoaError(.userCancelled) }
                let rig = try ReadingFolioVolumeScene(prepared: assets, environment: environment)
                return rig
            } }
            guard !work.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.preparationGeneration else { return }
                do {
                    let ready = ReadingFolioVolumeView(rig: try result.get())
                    ready.frame = self.scene.bounds; ready.layoutIfNeeded(); ready.resetForOpening()
                    ready.prepare { [weak self] success in
                        guard let self, token == self.preparationGeneration else { return }
                        self.finishPreparation(book, ready: success ? ready : nil, error: success ? nil : "册页暂未准备好，请返回后重试。")
                    }
                } catch {
                    NSLog("ReadingFolioVolume preparation: %@", error.localizedDescription)
                    self.finishPreparation(book, ready: nil, error: "册页未能载入，请返回后重试。")
                }
            }
        }
    }
    private func finishPreparation(_ book: ReadingFolioNativeBook, ready: ReadingFolioVolumeView?, error: String?) {
        preparing.remove(book); cachedVolumes[book] = ready; preparationErrors[book] = error
        if ready != nil { remember(book) }
        while cachedVolumes.count > 1,
              cachedVolumes.values.reduce(0, { $0 + $1.estimatedResidentBytes }) > Self.cacheByteLimit,
              let oldest = cacheRecency.first(where: { $0 != book }) { evict(oldest) }
        if active, awaitingVolume, isPresented, nativeBook == book, let ready {
            showPreparedVolume(ready, book: book)
        }
        render(); clock()
    }
    private func showPreparedVolume(_ ready: ReadingFolioVolumeView, book: ReadingFolioNativeBook) {
        ready.resetForOpening(); volume = ready; ready.alpha = 0
        ready.frame = CGRect(x: 0, y: -bounds.height * 0.0075, width: bounds.width, height: bounds.height)
        scene.addSubview(ready); ready.layoutIfNeeded(); remember(book)
        ready.warmFirstFrame { [weak self, weak ready] success in
            guard let self, let ready, self.volume === ready, self.awaitingVolume,
                  self.isPresented, self.nativeBook == book else { return }
            guard success else {
                self.preparationErrors[book] = "册页暂未准备好，请返回后重试。"
                self.detachVolume(); self.evict(book); self.render(); return
            }
            guard self.active else { return }
            self.awaitingVolume = false; self.motion.open(reduced: self.reduced)
            self.frameClock.reset(); self.lastLabel = ""; self.render(); self.clock()
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }
    private func detachVolume() {
        volume?.cancelWarmup(); volume?.setActive(false); volume?.removeFromSuperview(); volume = nil
    }
    func present(source: ReadingFolioSource) -> Bool {
        guard !isPresented else { return false }
        guard let book = ReadingFolioNativeBook(rawValue: source.id) else { return false }
        self.source = source
        warmup?.cancel(); warmup = nil
        detachVolume()
        cardMotion.cancel(); reading.isHidden = true; pendingClose = false; awaitingVolume = false
        motion = ReadingFolioOpeningMotion()
        lastLabel = ""; isHidden = false
        awaitingVolume = true
        if let ready = cachedVolumes[book] { showPreparedVolume(ready, book: book) }
        else { prepare(book) }
        render(); clock()
        UIAccessibility.post(notification: .layoutChanged, argument: awaitingVolume ? self : pageLabel)
        return true
    }
    func close() {
        guard isPresented else { return }
        if awaitingVolume { awaitingVolume = false; completeIfClosed(); return }
        if cardMotion.showsReading {
            pendingClose = true; collapseCard()
            if reduced && !cardMotion.showsReading { close() }
            return
        }
        if cardMotion.holdsPreview {
            pendingClose = true; _ = cardMotion.putBack(reduced: reduced)
            if cardMotion.holdsPreview { render(); clock(); return }
        }
        pendingClose = false
        volume?.beginClosing(motion)
        motion.close(reduced: reduced); render(); completeIfClosed(); clock()
    }
    private func completeIfClosed() {
        guard motion.phase == .closed, isPresented, !cardMotion.holdsPreview, !awaitingVolume else { return }
        showingInstructions = false
        isHidden = true; detachVolume(); stop(); onClose?()
    }
    @objc private func toggleInstructions() {
        guard motion.canTurn, !cardMotion.holdsPreview, motion.spread != 1,
              let source, learnedExtraction.contains(source.id) else { return }
        showingInstructions.toggle()
        lastLabel = ""
        render()
    }

    private func move(_ direction: Int) {
        guard !cardMotion.holdsPreview else { return }
        motion.move(direction, reduced: reduced); render(); clock()
    }
    @objc private func tappedCard(_ tap: UITapGestureRecognizer) {
        guard motion.canTurn, !cardMotion.showsReading, let volume,
              volume.frame.contains(tap.location(in: self)),
              volume.containsCard(at: tap.location(in: volume)) else { return }
        _ = beginCardPreview()
    }
    @discardableResult private func beginCardPreview() -> Bool {
        guard motion.canTurn, motion.spread != 1, let volume, let source else { return false }
        if cardMotion.canExpand {
            guard let card = source.cards.first(where: { $0.page == (motion.spread == 2 ? 5 : 1) }) else { return false }
            reading.configure(source: source, card: card, image: volume.readingPaper)
            if cardMotion.expand(reduced: reduced) {
                learnedExtraction.insert(source.id)
                showingInstructions = false
            }
        } else if !cardMotion.begin(reduced: reduced) { return false }
        render(); clock()
        UIAccessibility.post(notification: .announcement, argument: cardMotion.showsReading ? "展开试阅。" : "卡片滑出册页，再次轻点展开内容。")
        return true
    }
    private func putBackCard() {
        guard cardMotion.putBack(reduced: reduced) else { return }
        render(); clock()
    }
    private func collapseCard() {
        guard cardMotion.collapse(reduced: reduced) else { return }
        render(); clock()
    }
    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) { move(gesture.direction == .left ? 1 : -1) }
    override func accessibilityPerformEscape() -> Bool { close(); return true }
    private func render() {
        guard let source, bounds.width > 0 else { return }
        let w = bounds.width, h = bounds.height, amount = CGFloat(motion.amount)
        if awaitingVolume {
            let preparationError = nativeBook.flatMap { preparationErrors[$0] }
            let failed = preparationError != nil
            // Preserve the real cover behind this transparent view; no replacement loading page.
            pageLabel.text = failed ? "册页暂未就绪" : "正在打开…"
            note.text = preparationError
            closeButton.setTitle("回到册间", for: .normal); closeButton.isEnabled = true
            for view in [pageLabel, note, closeButton] { view.alpha = 1 }
            previous.isHidden = true; nextPage.isHidden = true
            previous.isEnabled = false; nextPage.isEnabled = false
            cardAccess.isAccessibilityElement = false; cardAccess.accessibilityElementsHidden = true
            reading.isHidden = true; dim.alpha = failed ? 0.2 : 0
            isAccessibilityElement = false
            accessibilityLabel = failed ? nil : source.title + "，正在打开"
            accessibilityHint = failed ? nil : "两指轻擦可返回册间。"
            if let preparationError, lastLabel != preparationError {
                lastLabel = preparationError
                UIAccessibility.post(notification: .layoutChanged, argument: pageLabel)
            }
            onProgress?(); return
        }
        isAccessibilityElement = false; accessibilityLabel = nil; accessibilityHint = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let volume {
            volume.frame = CGRect(x: 0, y: -h * 0.0075, width: w, height: h)
            volume.pose(motion, card: cardMotion)
            volume.alpha = motion.appearance.pages * (1 - 0.45 * cardMotion.expansion)
        }
        let cardFrame = volume.flatMap { v in v.cardFrame(spread: motion.spread).map { v.convert($0, to: self) } }
            ?? CGRect(x: w * 0.52, y: h * 0.32, width: w * 0.3, height: h * 0.23)
        reading.pose(cardMotion, from: cardFrame,
                     to: CGRect(x: 22, y: max(safeAreaInsets.top + 55, h * 0.12), width: w - 44, height: h * 0.65))
        dim.alpha = amount
        onProgress?()
        CATransaction.commit()
        for view in [pageLabel, note, previous, nextPage, closeButton] { view.alpha = cardMotion.holdsPreview ? 1 : amount }
        pageLabel.alpha *= 1 - cardMotion.expansion
        previous.isHidden = cardMotion.holdsPreview; nextPage.isHidden = cardMotion.holdsPreview
        cardAccess.isAccessibilityElement = volume != nil && motion.canTurn && motion.spread != 1 && (cardMotion.phase == .idle || cardMotion.canExpand)
        cardAccess.accessibilityElementsHidden = !cardAccess.isAccessibilityElement
        cardAccess.frame = cardFrame
        let cardName = nativeBook?.accessibilityName ?? source.title
        cardAccess.accessibilityLabel = cardMotion.canExpand ? "展开\(cardName)卡片内容" : "\(cardName)夹页卡片"
        let key = "\(source.id):\(motion.phase):\(motion.spread):\(cardMotion.phase)"
        if lastLabel != key {
            lastLabel = key
            pageLabel.text = "第 \(motion.spread * 2 + 1)–\(motion.spread * 2 + 2) 页 / 6 页"
            note.text = motion.spread == 1 ? "这一页留白，继续翻阅可见卡片" : "轻点卡片将它取出，再点一次展开"
            let familiar = learnedExtraction.contains(source.id) && motion.canTurn && motion.spread != 1 && !cardMotion.holdsPreview
            if familiar && !showingInstructions { note.text = "轻点查看取卡提示" }
            note.accessibilityTraits = familiar ? .button : .staticText
            note.accessibilityHint = familiar ? (showingInstructions ? "轻点收起提示" : "轻点查看取卡方式") : nil
            closeButton.setTitle("合上册子", for: .normal)
            previous.isEnabled = motion.canTurn && motion.spread > 0
            nextPage.isEnabled = motion.canTurn && motion.spread < ReadingFolioOpeningMotion.spreadCount - 1
            previous.tintColor = ReadingFolioArtwork.paper.withAlphaComponent(previous.isEnabled ? 1 : 0.3)
            nextPage.tintColor = ReadingFolioArtwork.paper.withAlphaComponent(nextPage.isEnabled ? 1 : 0.3)
            closeButton.isEnabled = motion.phase != .closing
            if cardMotion.holdsPreview {
                pageLabel.text = cardMotion.canExpand ? "再点卡片，展开内容" : (cardMotion.phase == .returning ? "轻轻放回页中" : "卡片滑出册页")
                note.text = cardMotion.phase == .reading ? "轻点「回到卡片」收起试阅" : cardMotion.canReturn ? "轻点「放回页中」归还卡片" : nil
                closeButton.setTitle(cardMotion.showsReading ? "回到卡片" : cardMotion.canReturn ? "放回页中" : cardMotion.phase == .returning ? "正在放回" : "正在滑出", for: .normal)
                closeButton.isEnabled = cardMotion.canReturn || cardMotion.phase == .reading || cardMotion.phase == .expanding
            }
        }
    }
    private func stop() { link?.invalidate(); link = nil; frameClock.reset() }
    private func clock() {
        volume?.setActive(active && isPresented && window != nil && UIApplication.shared.applicationState == .active)
        guard active, isPresented, window != nil, UIApplication.shared.applicationState == .active,
              (motion.isAnimating || cardMotion.isAnimating), !reduced else { stop(); return }
        if link == nil {
            let l = CADisplayLink(target: target, selector: #selector(ReadingFolioOpeningTarget.tick(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common); link = l; frameClock.reset()
        }
    }
    fileprivate func tick(_ l: CADisplayLink) {
        let dt = frameClock.delta(timestamp: l.timestamp, now: CACurrentMediaTime())
        guard dt > 0 else { return }
        motion.advance(dt * (volume == nil ? 1 : ReadingFolioVolumePose.clockRate(motion.phase)))
        let oldPhase = cardMotion.phase
        cardMotion.advance(dt * (nativeBook?.cardClockRate ?? 1))
        if pendingClose {
            if cardMotion.canReturn { putBackCard() }
            else if cardMotion.phase == .idle { close() }
        }
        render(); completeIfClosed(); clock()
        if oldPhase != cardMotion.phase, cardMotion.phase == .reading {
            UIAccessibility.post(notification: .layoutChanged, argument: reading)
        } else if oldPhase == .collapsing, cardMotion.canExpand {
            UIAccessibility.post(notification: .layoutChanged, argument: cardAccess)
        }
    }
    @objc private func environment(_ note: Notification) {
        if note.name == UIApplication.didReceiveMemoryWarningNotification || note.name == UIApplication.didEnterBackgroundNotification {
            discardInactiveVolumes(); return
        }
        if note.name == UIApplication.willResignActiveNotification { volume?.setActive(false); stop(); return }
        if reduced {
            motion.settle(); cardMotion.settle()
            if pendingClose {
                if cardMotion.canReturn { _ = cardMotion.putBack(reduced: true) }
                if cardMotion.phase == .idle { close() }
            }
            render(); completeIfClosed()
        }
        frameClock.reset(); clock()
    }
}
