import Foundation
import simd

/// Fallback for older display caches without per-face normals. Keep the
/// original coordinates and winding, splitting only the shading vertices.
struct SWCreaseMesh {
  private(set) var positions = [Float]()
  private(set) var normals = [SIMD3<Float>]()
  private(set) var indices = [UInt32]()

  @_optimize(speed)
  init(_ data: Data, vertices n: Int, triangles faces: Int) throws {
    guard n > 0, faces > 0, n <= data.count / 12, faces <= data.count / 12,
          data.count == (n + faces) * 12 else { throw SWFailure("零件网格大小不匹配。") }
    positions.reserveCapacity(n * 3)
    normals.reserveCapacity(n)
    indices.reserveCapacity(faces * 3)
    var heads = [Int](repeating: -1, count: n)
    var previous = [Int]()
    previous.reserveCapacity(n)
    // 30 degrees admits the small facets of cylinders, but excludes
    // chamfers and plate walls from the broad face's lighting.
    let threshold: Float = 0.8660254
    try data.withUnsafeBytes { raw in
      let f = raw.bindMemory(to: Float.self)
      let ids = raw.bindMemory(to: UInt32.self)
      func point(_ i: Int) -> SIMD3<Float> { SIMD3(f[3*i], f[3*i+1], f[3*i+2]) }
      for offset in stride(from: 3*n, to: ids.count, by: 3) {
        let a = Int(ids[offset]), b = Int(ids[offset+1]), c = Int(ids[offset+2])
        guard a < n, b < n, c < n else { throw SWFailure("三角面索引超出范围。") }
        let cross = simd_cross(point(b) - point(a), point(c) - point(a))
        let length = simd_length(cross)
        guard length.isFinite else { throw SWFailure("零件网格坐标无效。") }
        if length == 0 { continue }
        let face = cross / length
        for k in 0..<3 {
          let src = Int(ids[offset+k])
          var dst = heads[src]
          while dst >= 0 && simd_dot(normals[dst], face) < threshold * simd_length(normals[dst]) {
            dst = previous[dst]
          }
          if dst < 0 {
            dst = normals.count
            previous.append(heads[src])
            heads[src] = dst
            let p = point(src)
            positions.append(p.x); positions.append(p.y); positions.append(p.z)
            normals.append(.zero)
          }
          normals[dst] += face
          indices.append(UInt32(dst))
        }
      }
    }
    guard !indices.isEmpty else { throw SWFailure("没有有效的三角面。") }
    for i in normals.indices { normals[i] = simd_normalize(normals[i]) }
  }
}
