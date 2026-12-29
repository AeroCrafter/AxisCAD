import AppKit

// This panel lives only between AppKit startup and the first ready workspace.
// It never activates itself or delays a pending Finder open event.
final class LaunchWindow: NSPanel {
    private let art: LaunchArtwork
    private let indicator=NSProgressIndicator()
    private var finished=false
    override var canBecomeKey:Bool { !art.launching }
    override var canBecomeMain:Bool { false }

    init(launching:Bool, image:URL?=nil){
        art=LaunchArtwork(launching:launching,image:image)
        super.init(contentRect:art.frame,styleMask:launching ? [.borderless,.nonactivatingPanel]:[.borderless],backing:.buffered,defer:false)
        identifier=NSUserInterfaceItemIdentifier(launching ? "AxisCAD.Startup":"AxisCAD.About")
        title=launching ? "AxisCAD":"关于 AxisCAD"
        isReleasedWhenClosed=false;appearance=NSAppearance(named:.aqua)
        isMovableByWindowBackground = !launching
        hidesOnDeactivate=true;hasShadow=true
        contentView=art
        if launching {
            level = .floating
            indicator.style = .bar
            indicator.controlSize = .small
            indicator.isIndeterminate=true
            indicator.frame=CGRect(x:0,y:1,width:art.frame.width,height:5)
            indicator.autoresizingMask=[.width,.maxYMargin]
            art.addSubview(indicator)
        }else{
            let button=NSButton(title:"确定",target:self,action:#selector(performClose(_:)))
            button.frame=CGRect(x:art.frame.width-108,y:11,width:88,height:32)
            button.keyEquivalent="\r";button.bezelStyle = .rounded
            art.addSubview(button)
        }
    }
    func present(){
        center()
        if art.launching { orderFront(nil);indicator.startAnimation(nil) }
        else { makeKeyAndOrderFront(nil) }
        displayIfNeeded()
    }
    func dismiss(){
        guard !finished else{return}
        finished=true;indicator.stopAnimation(nil)
        if let parent {parent.removeChildWindow(self)}
        orderOut(nil)
    }
    override func cancelOperation(_ sender:Any?){dismiss()}
    override func performClose(_ sender:Any?){dismiss()}
}

private final class LaunchArtwork:NSView {
    let launching:Bool
    private let part:NSImage?
    private let version:String
    init(launching:Bool,image:URL?){
        self.launching=launching
        let url=image ?? Bundle.main.url(forResource:"Part",withExtension:"png")
        part=url.flatMap(NSImage.init(contentsOf:))
        version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        super.init(frame:CGRect(x:0,y:0,width:678,height:350))
        setAccessibilityElement(true)
        setAccessibilityLabel("AxisCAD "+version+(launching ? " 正在打开工作区":""))
    }
    required init?(coder:NSCoder){fatalError()}
    override func draw(_ dirtyRect:NSRect){
        NSColor.white.setFill();bounds.fill()
        let border=NSColor(white:0.81,alpha:1)
        let secondary=NSColor(white:0.37,alpha:1)
        let red=NSColor(srgbRed:0.76,green:0.10,blue:0.135,alpha:1)
        func text(_ text:String,_ x:CGFloat,_ y:CGFloat,_ font:NSFont,_ color:NSColor){
            (text as NSString).draw(at:CGPoint(x:x,y:y),withAttributes:[.font:font,.foregroundColor:color])
        }
        let face=NSFontManager.shared.convert(.systemFont(ofSize:50,weight:.bold),toHaveTrait:.italicFontMask)
        text("AxisCAD",31,246,face,red)
        text("版本 "+version+"  ·  macOS",35,213,.systemFont(ofSize:19,weight:.medium),secondary)
        part?.draw(in:CGRect(x:257,y:49,width:410,height:293))
        NSColor(white:0.967,alpha:1).setFill()
        CGRect(x:0,y:0,width:bounds.width,height:54).fill()
        border.setFill();CGRect(x:0,y:54,width:bounds.width,height:1).fill()
        let status=launching ? "正在打开工作区…":"AxisCAD for macOS  "+version
        text(status,26,20,.systemFont(ofSize:13),.labelColor)
        border.setStroke();NSBezierPath(rect:bounds.insetBy(dx:0.5,dy:0.5)).stroke()
    }
}

extension AppDelegate {
    func applicationWillFinishLaunching(_ notification:Notification){
        let process=ProcessInfo.processInfo
        guard !UserDefaults.standard.bool(forKey:"AxisHideStartup"),
              process.environment["AXIS_SMOKE"]==nil,book==nil else{return}
        let panel=LaunchWindow(launching:true)
        launchWindow=panel;panel.present()
    }
    func finishLaunchingPanel(){
        launchWindow?.dismiss();launchWindow=nil
    }
}

extension Studio {
    func showAboutWindow(){
        aboutWindow?.dismiss()
        let about=LaunchWindow(launching:false)
        aboutWindow=about;about.present()
        if let ownerWindow{
            let f=ownerWindow.frame
            about.setFrameOrigin(CGPoint(x:f.midX-about.frame.width/2,y:f.midY-about.frame.height/2))
            ownerWindow.addChildWindow(about,ordered:.above)
        }
    }
    func openStartupPage(){
        guard atStart,!busy,chooser==nil,ownerWindow?.attachedSheet==nil else{return}
        switch UserDefaults.standard.integer(forKey:"AxisStartupPage"){
        case 1 where !UserDefaults.standard.bool(forKey:"AxisSkipWelcome"):presentHome(0)
        case 1,2:break
        default:chooseDocument()
        }
    }
}

#if AXIS_TEST
func verifyStartup(_ dir:URL) {
    for launching in [true,false] {
        let panel=LaunchWindow(launching:launching)
        precondition(panel.canBecomeKey != launching)
        let view=panel.contentView!
        view.layoutSubtreeIfNeeded()
        let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let image=bitmap.representation(using:.png,properties:[:])!
        try! image.write(to:dir.appendingPathComponent(launching ? "launch-window.png":"about-window.png"))
        panel.dismiss()
    }
    print("PASS startup panel leaves keyboard focus with document and about window accepts keyboard")
}
#endif
