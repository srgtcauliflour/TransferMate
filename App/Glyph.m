#import "Glyph.h"
#import <JavaScriptCore/JavaScriptCore.h>
#import <CommonCrypto/CommonDigest.h>
#import "Transfer.h"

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
@property(nonatomic,strong) NSMutableData *assembled;
@property(nonatomic,strong) NSMutableIndexSet *parts;
@property(nonatomic,strong) NSData *key;
@property(nonatomic) NSUInteger count, depth;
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
- (NSUInteger)received { return self.parts.count; }
- (BOOL)start:(NSData *)payload {
    if (!payload.length || payload.length > GLYPH_MAX) return NO;
    JSValue *bytes = array(self.js,payload), *digest = array(self.js,identifier(payload));
    if (!bytes || !digest) return NO;
    self.count = [[self.js[@"tmStart"] callWithArguments:@[bytes,digest]] toUInt32];
    return !self.js.exception && self.count > 0;
}
- (UIImage *)frame:(NSUInteger)index {
    if (index >= self.count) return nil;
    JSValue *image = [self.js[@"tmFrame"] callWithArguments:@[@(index)]];
    if (!image.isObject) return nil;
    size_t width = image[@"width"].toUInt32;
    if (!width || width > 2048 || width != image[@"height"].toUInt32) return nil;
    NSData *pixels = copyBytes(image[@"data"],width*width*4);
    if (!pixels) return nil;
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
    JSValue *input = array(self.js,rgba);
    if (!input) return nil;
    JSValue *frame = [self.js[@"tmRead"] callWithArguments:@[input,@(width),@(height)]];
    if (!frame.isObject) return nil;
    NSUInteger size = frame[@"size"].toUInt32, cap = frame[@"capacity"].toUInt32;
    NSUInteger depth = frame[@"depth"].toUInt32, index = frame[@"index"].toUInt32;
    NSUInteger count = frame[@"total"].toUInt32;
    if (size < 5 || size > GLYPH_MAX || depth < 1 || depth > 3 || cap != depth*764-32 ||
        count != (size+cap-1)/cap || index >= count) return nil;
    NSData *key = copyBytes(frame[@"id"],16);
    NSUInteger offset = index*cap;
    NSData *piece = copyBytes(frame[@"bytes"],MIN(cap,size-offset));
    if (!key || !piece) return nil;
    if (!self.key) {
        self.parts = [NSMutableIndexSet indexSet];
        self.assembled = [NSMutableData dataWithLength:size];
        self.key = key;
        self.count = count;
        self.depth = depth;
    }
    if (![self.key isEqual:key] || size != self.assembled.length || self.depth != depth) {
        self.issue = @"Different file. Return to the first display or cancel.";
        return nil;
    }
    NSRange range = NSMakeRange(offset,piece.length);
    if ([self.parts containsIndex:index]) {
        if (![[self.assembled subdataWithRange:range] isEqual:piece])
            self.issue = @"Conflicting frame. Cancel and scan again.";
        return nil;
    }
    [self.assembled replaceBytesInRange:range withBytes:piece.bytes];
    [self.parts addIndex:index];
    if (self.received < self.count) return nil;
    if (![identifier(self.assembled) isEqual:self.key]) {
        self.issue = @"File check failed. Scanning again…";
        [self.parts removeAllIndexes];
        return nil;
    }
    NSData *payload = self.assembled;
    self.assembled = nil;
    self.parts = nil;
    self.key = nil;
    return payload;
}
@end
