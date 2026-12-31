import Foundation

/// An inextensible centreline curl of the existing sheet, not a replacement page texture.
/// Source topology, UVs and thickness are retained; the morpher blends back to the exact rest mesh.
enum ReadingFolioPaperCurl {
    static let width = 0.21, middle = 0.00599, angle = 0.95
    private static let samples = 512
    private static let arc: [SIMD2<Double>] = {
        var values = [SIMD2<Double>(0,0)], sum = SIMD2<Double>(0,0)
        let step = width/Double(samples)
        for i in 0..<samples {
            let u = (Double(i)+0.5)/Double(samples), a = angle*u*u
            sum += SIMD2(cos(a),sin(a))*step; values.append(sum)
        }
        return values
    }()
    static func bend(_ position: SIMD3<Double>, _ normal: SIMD3<Double>, reversed: Bool = false,
                     pageWidth: Double = width) -> (SIMD3<Double>, SIMD3<Double>) {
        let width = pageWidth
        let direction = reversed ? -1.0 : 1.0
        let along = position.x+width/2, u = min(1,max(0,along/width))
        let index = min(samples-1,Int(u*Double(samples))), fraction = u*Double(samples)-Double(index)
        let original = arc[index]*(1-fraction)+arc[index+1]*fraction
        let centre = pageWidth == Self.width ? original : original * (pageWidth/Self.width)
        let a = direction*angle*u*u, c = cos(a), s = sin(a), extra = along-u*width
        let h = position.y-middle
        let point = SIMD3(-width/2+centre.x+extra*c-h*s, middle+direction*centre.y+extra*s+h*c, position.z)
        // Inverse-transpose of the bent sheet's differential, including its physical thickness.
        let stretch = 1-h*2*direction*angle*u/width
        let n = SIMD3(c*normal.x/stretch-s*normal.y, s*normal.x/stretch+c*normal.y, normal.z)
        let length = sqrt(n.x*n.x+n.y*n.y+n.z*n.z)
        return (point,n/max(1e-12,length))
    }
    static func targetData(_ mesh: ReadingFolioVolumeAsset.Mesh, source: Data, reversed: Bool = false,
                           pageWidth: Double = width) -> Data {
        var result = source.subdata(in: mesh.vertexOffset..<(mesh.vertexOffset+mesh.vertexCount*32))
        result.withUnsafeMutableBytes { raw in
            for i in 0..<mesh.vertexCount {
                func get(_ channel: Int) -> Double {
                    Double(Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:i*32+channel*4,as:UInt32.self))))
                }
                let (p,n)=bend(SIMD3(get(0),get(1),get(2)),SIMD3(get(3),get(4),get(5)),reversed:reversed,pageWidth:pageWidth)
                for (j,value) in [p.x,p.y,p.z,n.x,n.y,n.z].enumerated() {
                    raw.storeBytes(of:Float(value).bitPattern.littleEndian,toByteOffset:i*32+j*4,as:UInt32.self)
                }
            }
        }
        return result
    }
}
