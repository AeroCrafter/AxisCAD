import AppKit
import SceneKit
import ImageIO
import simd

/// SOLIDWORKS standard view lights are defined relative to the viewer.
struct SWSavedLight: Decodable {
  let intensity: CGFloat
  let color: UInt32
  let direction: [Float]?

  static let fallback = [
    Self(intensity: 0.28, color: 0xffffff, direction: nil),
    Self(intensity: 0.92, color: 0xffffff, direction: [3,5,6]),
    Self(intensity: 0.48, color: 0xffffff, direction: [-4,2,-2])
  ]

  func attach(to parent: SCNNode) {
    let node = SCNNode()
    let light = SCNLight()
    node.light = light
    light.type = direction == nil ? .ambient : .directional
    light.intensity = intensity * 1000
    light.color = NSColor(srgbRed: CGFloat(color & 255)/255, green: CGFloat((color >> 8) & 255)/255,
                          blue: CGFloat((color >> 16) & 255)/255, alpha: 1)
    if let v = direction, v.count == 3 {
      node.simdPosition = SIMD3(v[0],v[1],v[2])
      node.look(at: SCNVector3Zero)
    }
    parent.addChildNode(node)
  }
}

/// Saved face strips in part-local coordinates. Each group has a single appearance.
struct SWStripGroup: Decodable {
  let vertices, strips: Int
  let uv, edges: Bool
  let rgb, texture, normal: String?
  let specular, gloss, transparency, emission: CGFloat?
  let tile: [Float]?
}

final class SWTextures {
  let folder: URL
  private var images = [String:CGImage]()
  private(set) var failed = Set<String>()
  var count: Int { images.count }
  init(_ folder: URL) { self.folder = folder }

  // The X byte in the SOLIDWORKS XRGB normal maps may be zero. It is not alpha.
  private func dds(_ data: Data) -> CGImage? {
    guard data.count >= 128, data.starts(with: [68,68,83,32]) else { return nil }
    func word(_ offset: Int) -> Int {
      data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }
    let w = word(16), h = word(12)
    guard word(4) == 124, word(76) == 32, word(80) & 64 != 0, word(84) == 0,
          word(88) == 32, word(92) == 0xff0000, word(96) == 0xff00, word(100) == 0xff,
          (1...4096).contains(w), (1...4096).contains(h), data.count >= 128+w*h*4,
          let provider = CGDataProvider(data: data.subdata(in: 128..<(128+w*h*4)) as CFData)
    else { return nil }
    return CGImage(width:w, height:h, bitsPerComponent:8, bitsPerPixel:32, bytesPerRow:w*4,
                   space:CGColorSpaceCreateDeviceRGB(),
                   bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue)],
                   provider:provider, decode:nil, shouldInterpolate:true, intent:.defaultIntent)
  }

  private func load(_ name: String) -> CGImage? {
    guard name.hasPrefix("map-"), !name.contains("/"),
          let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
    if name.hasSuffix(".dds") { return dds(data) }
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
          let meta = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString:Any],
          let w = meta[kCGImagePropertyPixelWidth] as? Int,
          let h = meta[kCGImagePropertyPixelHeight] as? Int,
          (1...8192).contains(w), (1...8192).contains(h), w*h <= 16_777_216 else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
  }

  private func apply(_ name: String?, to property: SCNMaterialProperty) {
    guard let name, !failed.contains(name) else { return }
    guard let image = images[name] ?? load(name) else { failed.insert(name); return }
    images[name] = image
    property.contents = image
    property.wrapS = .repeat
    property.wrapT = .repeat
    property.mipFilter = .linear
    property.minificationFilter = .linear
    property.magnificationFilter = .linear
    property.maxAnisotropy = 16
  }

  func material(_ group: SWStripGroup) -> SCNMaterial {
    if group.texture==nil && group.normal==nil && group.specular==nil && group.gloss==nil &&
       group.emission==nil && group.transparency==nil {
      return ModelShading.material(group.rgb ?? ModelShading.standard)
    }
    let m = SCNMaterial()
    let rgb = UInt32(group.rgb ?? ModelShading.standard, radix: 16) ?? 0xB3B3B3
    let color = NSColor(srgbRed: CGFloat(rgb >> 16 & 255)/255,
                        green: CGFloat(rgb >> 8 & 255)/255, blue: CGFloat(rgb & 255)/255, alpha: 1)
    m.lightingModel = .blinn
    m.isDoubleSided = true
    m.diffuse.contents = color
    m.specular.contents = NSColor(white: 0.36 * (group.specular ?? 0.5), alpha: 1)
    m.shininess = group.gloss ?? 0.3
    m.transparency = 1 - (group.transparency ?? 0)
    m.writesToDepthBuffer = m.transparency == 1
    if let emission = group.emission, emission > 0 {
      m.emission.contents = color
      m.emission.intensity = emission
    }
    apply(group.texture, to: m.diffuse)
    apply(group.normal, to: m.normal)
    if group.normal != nil { m.normal.intensity = 0.75 }
    return m
  }
}

extension SWDisplay {
  /// Expand the small strip index arrays on the Mac. Sharing one geometry per
  /// reference keeps every occurrence selectable without duplicating buffers.
  @_optimize(speed)
  static func stripGeometry(_ item: NativeSWFile.Item, _ groups: [SWStripGroup],
                            _ data: Data, _ textures: SWTextures) throws -> SCNGeometry {
    let invalid = SWFailure("装配显示数据无效。")
    guard (1...4_000_000).contains(item.vertices), (1...2_000_000).contains(item.triangles),
          !groups.isEmpty, groups.count <= 1024, data.count % 4 == 0 else { throw invalid }
    let mapped = groups.contains { $0.texture != nil || $0.normal != nil }
    let stride = mapped ? 8 : 6
    var buffer = [Float]()
    buffer.reserveCapacity(stride*item.vertices)
    var elements = [SCNGeometryElement]()
    var edges = [UInt32]()
    var total = 0
    try data.withUnsafeBytes { bytes in
      let raw = bytes.bindMemory(to: Float.self)
      var cursor = 0
      for group in groups {
        let n = group.vertices
        let base = buffer.count / stride
        guard n > 0, n <= item.vertices-base, group.strips > 0, group.strips <= n/3 else { throw invalid }
        let normals = cursor+3*n
        let uv = normals+3*n
        let lengths = uv+(group.uv ? 2*n : 0)
        var edge = lengths+group.strips
        let nextGroup = edge + (group.edges ? 2*(n-group.strips) : 0)
        guard nextGroup <= raw.count else { throw invalid }
        let tile = group.tile ?? []
        let scale = tile.count == 2 && tile[0] > 0 && tile[1] > 0
          ? SIMD2<Float>(tile[0],tile[1]) : SIMD2<Float>(repeating: 10)
        // Keep one projection per strip. A dominant axis chosen per
        // vertex can stretch normal maps across a curved face.
        var stripEnd = 0
        var stripIndex = 0
        var axis = SIMD3<Float>(0,0,1)
        for k in 0..<n {
          let p = cursor+3*k, t = normals+3*k
          let v = SIMD3(raw[p], raw[p+1], raw[p+2])*1000
          let normal = SIMD3(raw[t], raw[t+1], raw[t+2])
          guard simd_length_squared(v) < 1e18, simd_length_squared(normal) < 1e8 else { throw invalid }
          buffer.append(v.x); buffer.append(v.y); buffer.append(v.z)
          buffer.append(normal.x); buffer.append(normal.y); buffer.append(normal.z)
          if mapped {
            let st: SIMD2<Float>
            if group.uv {
              st = SIMD2(raw[uv+k*2], raw[uv+k*2+1])
            } else {
              // Procedural bump maps may have only a physical tile size.
              // Project in part space so repeated or rotated parts stay aligned.
              if k == stripEnd {
                guard stripIndex < group.strips else { throw invalid }
                let length = Int(raw[lengths+stripIndex].bitPattern)
                guard length >= 3, length <= n-k else { throw invalid }
                stripEnd += length
                stripIndex += 1
                let mid = t + 3*(length/2)
                axis = SIMD3(raw[mid],raw[mid+1],raw[mid+2])
              }
              let a = abs(axis)
              if a.x >= a.y && a.x >= a.z {
                st = SIMD2(axis.x < 0 ? v.z : -v.z, v.y) / scale
              } else if a.y >= a.z {
                st = SIMD2(v.x, axis.y < 0 ? v.z : -v.z) / scale
              } else {
                st = SIMD2(axis.z < 0 ? -v.x : v.x, v.y) / scale
              }
            }
            guard st.x.isFinite, st.y.isFinite else { throw invalid }
            buffer.append(st.x); buffer.append(st.y)
          }
        }
        var indices = [UInt32]()
        indices.reserveCapacity(3*(n-2*group.strips))
        var next = base
        for s in 0..<group.strips {
          let length = Int(raw[lengths+s].bitPattern)
          guard length >= 3, length <= base+n-next else { throw invalid }
          if group.edges {
            // Only draw boundary IDs. Connecting all strip vertices
            // would show the tessellation through every planar face.
            if raw[edge+1].bitPattern != 0 {
              edges.append(UInt32(next)); edges.append(UInt32(next+1))
            }
            edge += 2
            for k in 2..<length {
              let b = UInt32(next+k)
              if raw[edge].bitPattern != 0 { edges.append(b-2); edges.append(b) }
              if raw[edge+1].bitPattern != 0 { edges.append(b-1); edges.append(b) }
              edge += 2
            }
          }
          for k in 0..<(length-2) {
            let a = UInt32(next+k)
            indices.append(a)
            indices.append(a+(k & 1 == 0 ? 1 : 2))
            indices.append(a+(k & 1 == 0 ? 2 : 1))
          }
          next += length
        }
        guard next == base+n else { throw invalid }
        total += indices.count/3
        elements.append(SCNGeometryElement(indices: indices, primitiveType: .triangles))
        cursor = nextGroup
      }
      guard cursor == raw.count, buffer.count == item.vertices*stride, total == item.triangles
      else { throw invalid }
    }
    let packed = buffer.withUnsafeBytes { Data($0) }
    func source(_ type: SCNGeometrySource.Semantic, _ offset: Int, _ size: Int) -> SCNGeometrySource {
      SCNGeometrySource(data:packed, semantic:type, vectorCount:item.vertices, usesFloatComponents:true,
                        componentsPerVector:size, bytesPerComponent:4, dataOffset:offset*4, dataStride:stride*4)
    }
    var sources = [source(.vertex,0,3), source(.normal,3,3)]
    if mapped { sources.append(source(.texcoord,6,2)) }
    var materials = groups.map { textures.material($0) }
    if !edges.isEmpty {
      let ink = SCNMaterial()
      ink.lightingModel = .constant
      ink.diffuse.contents = NSColor(white:0.06,alpha:1)
      ink.writesToDepthBuffer = false
      ink.shaderModifiers = [.geometry: """
        #pragma body
        _geometry.position.xyz += scn_node.inverseModelViewTransform[2].xyz * 0.012;
        """]
      materials.append(ink)
      elements.append(SCNGeometryElement(indices:edges,primitiveType:.line))
    }
    let geometry = SCNGeometry(sources:sources, elements:elements)
    geometry.materials = materials
    return geometry
  }
}
