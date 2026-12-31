import UIKit

@main
final class FolioApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = FolioGallery()
        self.window = window
        window.makeKeyAndVisible()
        return true
    }
}

/// The front artwork is an unlettered PNG. A separate UIKit label can be renamed or hidden.
final class FolioGallery: UIViewController {
    private let books = ReadingFolioSource.all
    private let reader = ReadingFolioOpeningView()
    private let stage = UIView()
    private let ambient = CAGradientLayer()
    private let disk = CAGradientLayer()
    private let cover = UIImageView()
    private let heading = UILabel(), eyebrow = UILabel(), name = UILabel(), position = UILabel()
    private let previous = UIButton(type: .system), forwardButton = UIButton(type: .system), openButton = UIButton(type: .system)
    private var selected = 0
    private var item: ReadingFolioSource { books[selected] }
    private let ivory = ReadingFolioArtwork.paper
    private let gilt = ReadingFolioArtwork.gold
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white:0.046, alpha:1)
        view.layer.addSublayer(ambient)
        ambient.colors = [0x142624,0x111B1D,0x090E10].map { ReadingFolioArtwork.color(UInt32($0)).cgColor }
        disk.type = .radial
        disk.startPoint = CGPoint(x:0.5,y:0.46)
        disk.endPoint = CGPoint(x:1.04,y:0.97)
        view.layer.addSublayer(disk)
        view.addSubview(stage)
        for (label, size) in [(heading,23.0),(eyebrow,11.0),(name,23.0),(position,12.0)] {
            label.textColor = label == heading || label == name ? ivory : gilt
            label.font = ReadingFolioArtwork.font(size)
            label.textAlignment = .center
            stage.addSubview(label)
        }
        heading.text = "纸 上 拾 珍"
        eyebrow.attributedText = NSAttributedString(string:"FOLIO TREASURES", attributes:[
            .kern: 3.3, .font: UIFont(name:"Georgia",size:10) ?? UIFont.systemFont(ofSize:10)])
        position.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        for (button,symbol,caption) in [(previous,"chevron.left","上一本"),(forwardButton,"chevron.right","下一本")] {
            button.setImage(UIImage(systemName:symbol),for:.normal)
            button.tintColor = gilt
            button.layer.cornerRadius = 23
            button.layer.borderWidth = 0.65
            button.layer.borderColor = gilt.withAlphaComponent(0.35).cgColor
            button.accessibilityLabel = caption
            stage.addSubview(button)
        }
        previous.addAction(UIAction { [weak self] _ in self?.change(-1) },for:.touchUpInside)
        forwardButton.addAction(UIAction { [weak self] _ in self?.change(1) },for:.touchUpInside)
        openButton.setTitle("翻 开 书 册",for:.normal)
        openButton.titleLabel?.font = ReadingFolioArtwork.font(17)
        openButton.setTitleColor(ReadingFolioArtwork.color(0x221A10),for:.normal)
        openButton.backgroundColor = gilt
        openButton.layer.cornerRadius = 24
        openButton.addAction(UIAction { [weak self] _ in self?.presentBook() },for:.touchUpInside)
        stage.addSubview(openButton)
        cover.contentMode = .scaleAspectFit
        cover.layer.shadowColor = UIColor.black.cgColor
        cover.layer.shadowRadius = 16
        cover.layer.shadowOpacity = 0.45
        cover.layer.shadowOffset = CGSize(width:0,height:12)
        cover.isUserInteractionEnabled = true
        cover.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(presentBook)))
        stage.addSubview(cover)
        for dir:UISwipeGestureRecognizer.Direction in [.left,.right] {
            let swipe = UISwipeGestureRecognizer(target:self,action:#selector(swiped(_:)))
            swipe.direction = dir
            stage.addGestureRecognizer(swipe)
        }
        reader.onClose = { [weak self] in
            guard let self else { return }
            self.stage.isUserInteractionEnabled = true
            self.updateOpacity()
            UIAccessibility.post(notification:.layoutChanged, argument:self.openButton)
        }
        reader.onProgress = { [weak self] in self?.updateOpacity() }
        view.addSubview(reader)
        change(0)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reader.setActive(true)
        reader.prewarm(source:item)
    }
    override func viewWillDisappear(_ animated: Bool) {
        reader.setActive(false)
        super.viewWillDisappear(animated)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds, safe = view.safeAreaLayoutGuide.layoutFrame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambient.frame = b
        disk.frame = b
        stage.frame = b
        reader.frame = b
        let mx=b.midX, top=safe.minY+max(9,safe.height*0.026)
        eyebrow.frame=CGRect(x:0,y:top,width:b.width,height:16)
        heading.frame=CGRect(x:0,y:top+19,width:b.width,height:32)
        let bottom=safe.maxY-max(15,safe.height*0.045)
        openButton.frame=CGRect(x:mx-85,y:bottom-48,width:170,height:48)
        let cy=bottom-105, half=min(158,mx-21)
        previous.frame=CGRect(x:mx-half,y:cy-19,width:46,height:46)
        forwardButton.frame=CGRect(x:mx+half-46,y:cy-19,width:46,height:46)
        name.frame=CGRect(x:mx-half+48,y:cy-24,width:2*half-96,height:32)
        position.frame=CGRect(x:0,y:cy+10,width:b.width,height:20)
        let y=heading.frame.maxY+14
        cover.bounds=CGRect(x:0,y:0,width:b.width*0.91,height:max(1,cy-45-y))
        cover.center=CGPoint(x:mx,y:y+cover.bounds.height/2)
        CATransaction.commit()
    }
    @objc private func swiped(_ g: UISwipeGestureRecognizer) { change(g.direction == .left ? 1 : -1) }
    private func change(_ delta: Int) {
        guard !reader.isPresented,!books.isEmpty else { return }
        selected=(selected+delta+books.count)%books.count
        let book=item
        let image=ReadingFolioArtwork.asset("Covers/"+book.id)
        let update = { self.cover.image=image }
        if delta != 0 && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with:cover,duration:0.27,options:[.transitionCrossDissolve,.allowUserInteraction],animations:update)
        } else { update() }
        disk.colors=[ReadingFolioArtwork.color(book.color).withAlphaComponent(0.52).cgColor,UIColor.clear.cgColor]
        name.text=book.title
        position.text=String(format:"%02d   /   %02d",selected+1,books.count)
        openButton.accessibilityLabel="翻开"+book.title
        if view.window != nil { reader.prewarm(source:book) }
    }
    private func updateOpacity() {
        let a=reader.appearance
        cover.alpha=a.cover
        for v in [heading,eyebrow,name,position,previous,forwardButton,openButton] { v.alpha=reader.isPreparing ? 0 : a.closedControls }
    }
    @objc private func presentBook() {
        if reader.present(source:item) {
            stage.isUserInteractionEnabled=false
            updateOpacity()
        }
    }
}
