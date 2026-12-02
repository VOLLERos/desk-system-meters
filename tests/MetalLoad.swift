// Seven seconds of offscreen Metal rendering. Read one pixel back before exiting.
import Foundation
import Metal
guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else { exit(2) }
let library = try gpu.makeLibrary(source: """
#include <metal_stdlib>
using namespace metal;
struct Vertex { float4 position [[position]]; };
vertex Vertex screen(uint i [[vertex_id]]) {
    float2 p[3] = {float2(-1,-1),float2(3,-1),float2(-1,3)};
    return {float4(p[i],0,1)};
}
fragment float4 shade(Vertex v [[stage_in]],constant float &phase [[buffer(0)]]) {
    float2 p = v.position.xy * .0031f + phase;
    for (int k=0; k<48; k++) p = sin(p.yx * 1.3f + p.xy * .7f + float(k)*.11f);
    return float4(p*.5f+.5f,phase*.01f,1);
}
""",options:nil)
let spec = MTLRenderPipelineDescriptor()
spec.vertexFunction = library.makeFunction(name:"screen")
spec.fragmentFunction = library.makeFunction(name:"shade")
spec.colorAttachments[0].pixelFormat = .rgba8Unorm
let pipeline = try gpu.makeRenderPipelineState(descriptor:spec)
let size = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1536,height:1536,mipmapped:false)
size.usage = .renderTarget
size.storageMode = .shared
guard let texture = gpu.makeTexture(descriptor:size) else { exit(3) }
let pass = MTLRenderPassDescriptor()
pass.colorAttachments[0].texture = texture
pass.colorAttachments[0].loadAction = .dontCare
pass.colorAttachments[0].storeAction = .store
let stop = ProcessInfo.processInfo.systemUptime + 7
var frames = 0
while ProcessInfo.processInfo.systemUptime < stop {
    try autoreleasepool {
        guard let command = queue.makeCommandBuffer() else { exit(4) }
        for _ in 0..<3 {
            guard let encoder = command.makeRenderCommandEncoder(descriptor:pass) else { exit(5) }
            var phase = Float(frames%100) / 7
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&phase,length:MemoryLayout<Float>.size,index:0)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
            encoder.endEncoding()
            frames += 1
        }
        command.commit(); command.waitUntilCompleted()
        if let error = command.error { throw error }
    }
}
var pixel: UInt32 = 0
texture.getBytes(&pixel,bytesPerRow:4,from:MTLRegionMake2D(256,256,1,1),mipmapLevel:0)
print("\(frames) offscreen frames, RGBA8 sample \(String(pixel,radix:16))")
