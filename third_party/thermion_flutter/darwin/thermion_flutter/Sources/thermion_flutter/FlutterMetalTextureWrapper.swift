import Foundation
import GLKit
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

// To register a native Metal texture with the Flutter compositor/texture registry, we need a wrapper
// that implements the [FlutterTexture] protocol.
//
// This is no longer managed by the native platform channel; all texture lifecycle ownership
// (register/unregister/textureFrameAvailable) now lives in [darwin_platform_texture_descriptor.dart].
// Dart looks up this class and its initializer through the Objective-C runtime.
// Keep the adapter internal so Swift does not export its FlutterTexture witnesses
// in the generated Objective-C header (copyPixelBuffer already lives in Flutter's header).
class FlutterMetalTextureWrapper : NSObject, FlutterTexture {

    private var texture: MetalTextureWrapper

    @objc init(texture: MetalTextureWrapper) {
        self.texture = texture
        super.init()
    }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        if self.texture.pixelBuffer == nil {
            return nil
        }
        return Unmanaged.passRetained(self.texture.pixelBuffer!)
    }

    func onTextureUnregistered(_ texture: FlutterTexture) {
        // Hook for the future #178 bug-2 safe surface release: this fires on
        // the raster thread once Flutter is done with the texture, which is the
        // ordering the Dart side needs before releasing the wrapper.
        print("Texture unregistered")
    }
}
