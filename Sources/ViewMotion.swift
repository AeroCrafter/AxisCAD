import AppKit
import SceneKit
import simd

// Interpolate the camera itself. SceneKit, the plane frame, SwiftUI strokes
// and pointer hit tests must all use the same orthographic projection.
extension OrbitView {
    func endMotion(finish:Bool=false){
        motionTimer?.invalidate();motionTimer=nil
        let target=motionTarget;motionTarget=nil
        if finish{target?.restore(self)}
    }
    func transition(_ action:()->Void){
        endMotion()
        let from=SketchViewpoint(self),a=simd_quatd(cameraAxes)
        action()
        let speed=MouseOptions.transition
        guard let window,speed>0,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else{return}
        let duration=Double(7-speed)*0.08
        let to=SketchViewpoint(self),b=simd_quatd(cameraAxes)
        let p=SIMD3<Double>(from.focus.x,from.focus.y,from.focus.z),q=SIMD3<Double>(to.focus.x,to.focus.y,to.focus.z)
        guard abs(simd_dot(a.vector,b.vector))<0.999999 || simd_distance(p,q)>1e-6 || abs(from.span-to.span)>1e-6 else{return}
        from.restore(self)
        motionTarget=to
        let start=ProcessInfo.processInfo.systemUptime
        let fps=Double(max(60,window.screen?.maximumFramesPerSecond ?? 60))
        let timer=Timer(timeInterval:1/fps,repeats:true){[weak self] timer in
            guard let self,self.motionTimer===timer else{timer.invalidate();return}
            let elapsed=(ProcessInfo.processInfo.systemUptime-start)/duration
            if elapsed>=1 || self.window==nil{self.endMotion(finish:true);return}
            let t=elapsed*elapsed*(3-2*elapsed)
            let axes=simd_double3x3(simd_slerp(a,b,t))
            self.setAxes(normal:axes.columns.2,up:axes.columns.1)
            let focus=p+(q-p)*t
            self.focusPoint=SCNVector3(focus.x,focus.y,focus.z)
            self.modelCenter=from.center+(to.center-from.center)*t
            self.sketchPlaneUnit=from.planeUnit+(to.planeUnit-from.planeUnit)*t
            self.radius=from.radius+(to.radius-from.radius)*t
            self.cameraNode.camera?.zNear=self.radius*0.0001
            self.cameraNode.camera?.zFar=self.radius*1000
            self.cameraNode.camera?.orthographicScale=from.span*pow(to.span/from.span,t)
            self.inMotionFrame=true;self.locate();self.inMotionFrame=false
        }
        motionTimer=timer
        RunLoop.main.add(timer,forMode:.common)
    }
}
