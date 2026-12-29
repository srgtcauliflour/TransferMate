#import <UIKit/UIKit.h>

// Use one serial queue per instance. Bytes in both directions are TG1 or one TG2 part.
@interface Glyph : NSObject
@property(nonatomic, readonly) NSUInteger received;
@property(nonatomic, readonly) NSUInteger count;
@property(nonatomic, readonly, copy) NSString *issue;
- (BOOL)start:(NSData *)payload;
- (UIImage *)frame:(NSUInteger)index;
- (NSData *)readRGBA:(NSData *)rgba width:(size_t)width height:(size_t)height;
@end

@interface GlyphPlayer : UIViewController
@property(nonatomic,strong) NSURL *codeURL;
@property(nonatomic) NSUInteger payloadSize;
@property(nonatomic) uint32_t parts;
@end
