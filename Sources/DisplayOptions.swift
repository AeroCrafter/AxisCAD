import AppKit
import SceneKit

enum DisplayStyle:Int,Codable,CaseIterable {
    case shadedEdges,shaded,hiddenRemoved,hiddenVisible,wire
    var name:String {
        ["带边线上色","上色","消除隐藏线","隐藏线可见","线架图"][rawValue]
    }
    var shadedFaces:Bool {self == .shadedEdges || self == .shaded}
    var edges:Bool {self != .shaded}
}

// Display choices are common to open and future tabs. Selection, cameras,
// isolation, sectioning and the in-progress operation always stay local.
struct DisplayOptions:Codable,Equatable {
    static let store=CommandLayout.preferences
    private static let key="AxisDisplayOptions"
    var style=DisplayStyle.shadedEdges
    var scene=0
    var shadows=false
    var occlusion=false
    var triad=true
    // SP5 Default scheme, converted from Windows COLORREF to sRGB.
    var edgeColor="000000"
    var highlightColor="FF8000"
    var selectedColor="53A9FF"
    var selectedFaceColor="0080FF"
    var highlight=true
    var showFilters=false
    var instant=true
    var shadedContours=true
    var automaticRelations=true
    var confirmationCorner=true
    var treeFilter=true
    var rapidSketch=false
    var instant2D=true
    var singleCommand=false

    static func decode(_ data:Data) throws ->Self {
        let decoder=JSONDecoder()
        if let saved=try? decoder.decode(Self.self,from:data){return saved}
        // Older installations saved the entire palette with any preference.
        // Preserve custom colors and use the old custom selection for both roles.
        guard var legacy=try JSONSerialization.jsonObject(with:data) as? [String:Any],legacy["selectedFaceColor"]==nil else{
            return try decoder.decode(Self.self,from:data)
        }
        let defaults=Self()
        if legacy["edgeColor"] as? String == "101010"{legacy["edgeColor"]=defaults.edgeColor}
        if legacy["highlightColor"] as? String == "FF9B2D"{legacy["highlightColor"]=defaults.highlightColor}
        if legacy["selectedColor"] as? String == "348AFF"{
            legacy["selectedColor"]=defaults.selectedColor
            legacy["selectedFaceColor"]=defaults.selectedFaceColor
        }else{legacy["selectedFaceColor"]=legacy["selectedColor"]}
        return try decoder.decode(Self.self,from:JSONSerialization.data(withJSONObject:legacy))
    }
    static func load()->Self {
        var value=store.data(forKey:key).flatMap{try? decode($0)} ?? Self()
        // Keep explicit choices made before display settings were shared.
        if let old=store.object(forKey:"AxisShadows") as? Bool{value.shadows=old}
        if let old=store.object(forKey:"AxisAmbientOcclusion") as? Bool{value.occlusion=old}
        if !(0...2).contains(value.scene){value.scene=0}
        return value
    }
    func save(){
        Self.store.set(try? JSONEncoder().encode(self),forKey:Self.key)
        Self.store.set(shadows,forKey:"AxisShadows")
        Self.store.set(occlusion,forKey:"AxisAmbientOcclusion")
    }
    func background()->Any {
        if scene==1{return NSColor.white}
        let shades=scene==0 ? ["FBFBFB","FFFFFF","DCE0E6","F0F1F3"]:["FFFFFF","EFF5FB","BED1E4"]
        let bg=NSImage(size:NSSize(width:10,height:720))
        bg.lockFocus()
        NSGradient(colors:shades.map{rgb($0)})?.draw(in:NSRect(x:0,y:0,width:10,height:720),angle:90)
        bg.unlockFocus()
        return bg
    }
}

struct DocumentProperties:Codable,Equatable {
    var shading=ModelShading.standard
    var grid=false
    var snap=true
    var spacing=10.0
    var subdivisions=10
    var antiAliasing=4
    var lengthDigits=3
    var massDigits=4
    var hiddenLines=true
    var viewNames=true
    var firstAngle=false

    var step:Double {spacing/Double(subdivisions)}
    var sampleMode:SCNAntialiasingMode {
        switch antiAliasing{case 0:return .none;case 2:return .multisampling2X;default:return .multisampling4X}
    }
    var valid:Bool {
        shading.count==6 && shading.allSatisfy(\.isHexDigit) &&
        (0.1...1000).contains(spacing) && (1...100).contains(subdivisions) && step>=0.01 &&
        [0,2,4].contains(antiAliasing) && (0...8).contains(lengthDigits) &&
        [2,3,4,5,6,8].contains(massDigits)
    }
    private static func key(_ assembly:Bool)->String {
        assembly ? "AxisAssemblyProperties":"AxisPartProperties"
    }
    static func template(_ assembly:Bool)->Self? {
        guard let data=DisplayOptions.store.data(forKey:key(assembly)),
              let value=try? JSONDecoder().decode(Self.self,from:data),value.valid else{return nil}
        return value
    }
    func saveTemplate(_ assembly:Bool) {
        let key=Self.key(assembly)
        if self==Self(){DisplayOptions.store.removeObject(forKey:key)}
        else if valid {DisplayOptions.store.set(try? JSONEncoder().encode(self),forKey:key)}
    }
}

extension Project {
    var documentProperties:DocumentProperties {properties ?? DocumentProperties()}
}

extension Studio {
    func shareDisplay(_ old:DisplayOptions) {
        guard old != displayOptions else{return}
        if curves.automatic != displayOptions.automaticRelations {curves.automatic=displayOptions.automaticRelations}
        if old.treeFilter && !displayOptions.treeFilter {search=""}
        if old.instant && !displayOptions.instant {orbit?.finishDepthDrag(commit:false)}
        if old.highlight != displayOptions.highlight || old.highlightColor != displayOptions.highlightColor {orbit?.clearHover()}
        native?.mouseView?.applyDisplay(displayOptions)
        guard !receivingDisplay else{return}
        displayOptions.save()
        for other in book?.tabs ?? [] where other !== self && other.displayOptions != displayOptions {
            other.receivingDisplay=true
            other.displayOptions=displayOptions
            other.receivingDisplay=false
        }
    }
    var drawEdges:Bool {
        get{displayOptions.style.edges}
        set{displayOptions.style=newValue ? .shadedEdges:.shaded}
    }
    var wireframe:Bool {
        get{displayOptions.style == .wire}
        set{if newValue {displayOptions.style = .wire}else if wireframe {displayOptions.style = .shadedEdges}}
    }
    var shadows:Bool {get{displayOptions.shadows} set{displayOptions.shadows=newValue}}
    var ambientOcclusion:Bool {get{displayOptions.occlusion} set{displayOptions.occlusion=newValue}}
    var showFilters:Bool {get{displayOptions.showFilters} set{displayOptions.showFilters=newValue}}
    var sceneStyle:Int {get{displayOptions.scene} set{displayOptions.scene=newValue}}
    var instant3D:Bool {get{displayOptions.instant} set{displayOptions.instant=newValue}}
    var shadeProfiles:Bool {get{displayOptions.shadedContours} set{displayOptions.shadedContours=newValue}}
    var automaticRelations:Bool {
        get{curves.automatic}
        set{displayOptions.automaticRelations=newValue;curves.automatic=newValue}
    }
    var grid:Bool {
        get{doc.documentProperties.grid}
        set{var p=doc.documentProperties;p.grid=newValue;applyProperties(p)}
    }
    var snap:Bool {
        get{doc.documentProperties.snap}
        set{var p=doc.documentProperties;p.snap=newValue;applyProperties(p)}
    }
    var sketchStep:Double {snap ? doc.documentProperties.step:0.01}

    func applyProperties(_ value:DocumentProperties) {
        guard value.valid,doc.documentProperties != value,native==nil,!atStart,!busy else{return}
        if drawingFile != nil {
            do {try refreshDrawing(value)}
            catch {notice(error.localizedDescription);return}
        }
        history.append(doc)
        if history.count>60{history.removeFirst()}
        future=[]
        doc.properties=value==DocumentProperties() ? nil:value
        dirty=true
    }
}

struct DesktopPreferences:Equatable {
    var startup=0
    var showLogo=true
    var welcome=true
    var pinned=true
    var compact=false
    var directD=false
    var reverse=false
    var centered=false
    var rotation=1.0
    var drag=true
    var arrowDegrees=15.0
    var fitStandard=true
    var transition=4
    var motionDetail=1
    var delayPreview=false
    var autoNormal=true
    var recentCount=12
    var display=DisplayOptions()

    init(){}
    init(_ s:Studio){
        let u=UserDefaults.standard
        welcome = !u.bool(forKey:"AxisSkipWelcome")
        startup=u.integer(forKey:"AxisStartupPage")
        if startup==1 && !welcome{startup=2}
        showLogo = !u.bool(forKey:"AxisHideStartup")
        pinned=u.object(forKey:"AxisMenuPinned") as? Bool ?? true
        compact=CommandLayout.preferences.bool(forKey:"AxisCompactCommands")
        directD=u.bool(forKey:"AxisDirectD")
        reverse=u.bool(forKey:"AxisReverseWheel")
        centered=u.bool(forKey:"AxisCenterZoom")
        arrowDegrees=MouseOptions.arrowDegrees
        fitStandard=MouseOptions.fitStandard
        transition=MouseOptions.transition
        motionDetail=MouseOptions.detail
        delayPreview=u.bool(forKey:"AxisDelayPreview")
        autoNormal=u.object(forKey:"AxisAutoNormal") as? Bool ?? true
        drag = !u.bool(forKey:"AxisDisableComponentDrag")
        rotation=MouseOptions.speed/0.008
        recentCount=Self.recentLimit
        display=s.displayOptions
    }
    static var recentLimit:Int {
        min(50,max(1,UserDefaults.standard.object(forKey:"AxisRecentCount") as? Int ?? 12))
    }
    func commit(_ s:Studio){
        // Never rewrite independent settings, including the migrated D shortcut,
        // when only the document or one display option changed.
        let old=Self(s),u=UserDefaults.standard
        if startup != old.startup{u.set(startup,forKey:"AxisStartupPage")}
        if welcome != old.welcome{u.set(!welcome,forKey:"AxisSkipWelcome")}
        if showLogo != old.showLogo{u.set(!showLogo,forKey:"AxisHideStartup")}
        if pinned != old.pinned{u.set(pinned,forKey:"AxisMenuPinned")}
        if compact != old.compact{CommandLayout.preferences.set(compact,forKey:"AxisCompactCommands")}
        if directD != old.directD{u.set(directD,forKey:"AxisDirectD")}
        if reverse != old.reverse{u.set(reverse,forKey:"AxisReverseWheel")}
        if centered != old.centered{u.set(centered,forKey:"AxisCenterZoom")}
        if rotation != old.rotation{u.set(rotation,forKey:"AxisRotationSpeed")}
        if arrowDegrees != old.arrowDegrees{u.set(arrowDegrees,forKey:"AxisArrowDegrees")}
        if fitStandard != old.fitStandard{u.set(!fitStandard,forKey:"AxisKeepViewScale")}
        if transition != old.transition{
            u.set(transition>0,forKey:"AxisViewAnimation")
            if transition>0{u.set(transition,forKey:"AxisTransitionSpeed")}
        }
        if motionDetail != old.motionDetail{u.set(motionDetail,forKey:"AxisMotionDetail")}
        if delayPreview != old.delayPreview{u.set(delayPreview,forKey:"AxisDelayPreview")}
        if autoNormal != old.autoNormal{u.set(autoNormal,forKey:"AxisAutoNormal")}
        if drag != old.drag{u.set(!drag,forKey:"AxisDisableComponentDrag")}
        if recentCount != old.recentCount{u.set(recentCount,forKey:"AxisRecentCount")}
        if display != old.display{s.displayOptions=display}
    }
}
