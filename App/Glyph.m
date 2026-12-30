#import "Glyph.h"
#import <JavaScriptCore/JavaScriptCore.h>
#import <CommonCrypto/CommonDigest.h>
#import "Transfer.h"
#import "Optics.h"

static NSData *identifier(NSData *data) {
    unsigned char md[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, md);
    return [NSData dataWithBytes:md length:16];
}

// Copy immediately. JavaScriptCore may move its buffers on the next API call.
static JSValue *array(JSContext *js, NSData *source) {
    JSGlobalContextRef ctx = js.JSGlobalContextRef;
    JSObjectRef a = JSObjectMakeTypedArray(ctx, kJSTypedArrayTypeUint8Array, source.length, NULL);
    if (!a) return nil;
    JSValue *value = [JSValue valueWithJSValueRef:a inContext:js];
    void *ptr = JSObjectGetTypedArrayBytesPtr(ctx, a, NULL);
    if (!ptr) return nil;
    memcpy(ptr, source.bytes, source.length);
    return value;
}
static NSData *copyBytes(JSValue *value, size_t expected) {
    if (!value.isObject || !expected) return nil;
    JSGlobalContextRef ctx = value.context.JSGlobalContextRef;
    JSObjectRef a = JSValueToObject(ctx, value.JSValueRef, NULL);
    if (!a || JSObjectGetTypedArrayByteLength(ctx, a, NULL) != expected) return nil;
    size_t offset = JSObjectGetTypedArrayByteOffset(ctx, a, NULL);
    JSObjectRef buffer = JSObjectGetTypedArrayBuffer(ctx, a, NULL);
    if (!buffer) return nil;
    const uint8_t *base = JSObjectGetArrayBufferBytesPtr(ctx, buffer, NULL);
    return base ? [NSData dataWithBytes:base + offset length:expected] : nil;
}

@interface Glyph ()
@property(nonatomic,strong) JSContext *js;
@property(nonatomic,strong) NSData *palette;
@property(nonatomic) NSUInteger count, received;
@property(nonatomic,copy) NSString *issue;
@end

@implementation Glyph
- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSURL *url = [NSBundle.mainBundle URLForResource:@"Glyph" withExtension:@"js"];
    if (!url) return nil;
    NSString *script = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    if (!script) return nil;
    _js = [JSContext new];
    [_js evaluateScript:script];
    if (_js.exception || !_js[@"tmRead"].isObject || !_js[@"tmFrame"].isObject) return nil;
    return self;
}
- (BOOL)start:(NSData *)payload {
    if (!payload.length || payload.length > GLYPH_MAX) return NO;
    JSValue *bytes = array(self.js,payload), *digest = array(self.js,identifier(payload));
    if (!bytes || !digest) return NO;
    self.count = [[self.js[@"tmStart"] callWithArguments:@[bytes,digest]] toUInt32];
    return !self.js.exception && self.count > 0;
}
- (UIImage *)frame:(NSUInteger)index {
    if (index >= self.count) return nil;
    if (!self.palette) self.palette = copyBytes([self.js[@"tmPalette"] callWithArguments:@[]],40);
    NSData *grid = copyBytes([self.js[@"tmGrid"] callWithArguments:@[@(index)]],TM_GRID*TM_GRID);
    size_t width = TM_SIDE;
    NSMutableData *pixels = [NSMutableData dataWithLength:width*width*4];
    if (!grid || !self.palette || !tm_render(grid.bytes,self.palette.bytes,pixels.mutableBytes)) return nil;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef cg = CGImageCreate(width,width,8,32,width*4,rgb,
        kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast,provider,NULL,false,kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(rgb);
    if (!cg) return nil;
    UIImage *result = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return result;
}
- (NSData *)readRGBA:(NSData *)rgba width:(size_t)width height:(size_t)height {
    self.issue = nil;
    if (width < 220 || height < 220 || width > 4096 || height > 4096 ||
        width*height > 5000000 || rgba.length != width*height*4) return nil;
    JSValue *frame = nil;
    NSMutableData *symbols = [NSMutableData dataWithLength:TM_SYMBOLS];
    if (tm_sample(rgba.bytes,width,height,symbols.mutableBytes)) {
        JSValue *input = array(self.js,symbols);
        if (input) frame = [self.js[@"tmSymbols"] callWithArguments:@[input]];
    }
    if (!frame.isObject) {
        // No confident native sample or a failed CC1 check. Give the full
        // original image to CauliGlyph for colour, blur and alignment retries.
        JSValue *input = array(self.js,rgba);
        if (!input) return nil;
        frame = [self.js[@"tmRead"] callWithArguments:@[input,@(width),@(height)]];
    }
    if (!frame.isObject || frame[@"ignored"].toBool) return nil;
    if (frame[@"conflict"].toBool) {
        self.issue = @"Different or conflicting frame. Resume the original scan or cancel.";
        return nil;
    }
    NSUInteger size = frame[@"size"].toUInt32;
    NSUInteger count = frame[@"total"].toUInt32, got = frame[@"received"].toUInt32;
    if (size < 5 || size > GLYPH_MAX || !count || got > count) return nil;
    self.count = count;
    self.received = got;
    if (got < count) return nil;
    NSData *payload = copyBytes(frame[@"bytes"],size);
    NSData *key = copyBytes(frame[@"id"],16);
    self.received = 0;
    if (!payload || !key || ![identifier(payload) isEqual:key]) {
        self.issue = @"File check failed. Scanning again…";
        return nil;
    }
    return payload;
}
@end
