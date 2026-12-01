import Foundation
import Metal

enum AssetError: Error { case missing(String), badFormat(String) }

/// Loads blobs baked by tools/asset-pipeline/bake.py.
enum AssetLoader {
    static func url(_ name: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Assets")
            ?? Bundle.module.url(forResource: name, withExtension: nil) else { throw AssetError.missing(name) }
        return url
    }

    /// 'ODYC' cube blob → MTLTexture (type .typeCube).
    static func cube(_ name: String, device: MTLDevice) throws -> MTLTexture {
        let data = try Data(contentsOf: url(name), options: .mappedIfSafe)
        guard data.count > 24, data.prefix(4) == Data("ODYC".utf8) else { throw AssetError.badFormat(name) }
        func u32(_ o: Int) -> Int { Int(data.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }) }
        let format = MTLPixelFormat(rawValue: UInt(u32(8)))!
        let n = u32(12), bpp = u32(16), flags = u32(20)
        var payload = data.subdata(in: 24..<data.count)
        if flags & 1 != 0 { payload = try (payload as NSData).decompressed(using: .zlib) as Data }
        let faceBytes = n * n * bpp
        guard payload.count == faceBytes * 6 else { throw AssetError.badFormat(name) }

        let desc = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: format, size: n, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { throw AssetError.badFormat(name) }
        payload.withUnsafeBytes { raw in
            for face in 0..<6 {
                tex.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, slice: face,
                            withBytes: raw.baseAddress! + face * faceBytes, bytesPerRow: n * bpp, bytesPerImage: faceBytes)
            }
        }
        tex.label = name
        return tex
    }

    /// 'ODYS' star blob → (buffer, count). Record: float3 dir + float3 linear rgb flux.
    static func stars(device: MTLDevice) throws -> (MTLBuffer, Int) {
        let data = try Data(contentsOf: url("stars.bin"))
        guard data.prefix(4) == Data("ODYS".utf8) else { throw AssetError.badFormat("stars.bin") }
        let count = Int(data.subdata(in: 8..<12).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        let body = data.subdata(in: 12..<data.count)
        guard body.count == count * 24, let buf = body.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: body.count) })
        else { throw AssetError.badFormat("stars.bin") }
        buf.label = "stars"
        return (buf, count)
    }
}
