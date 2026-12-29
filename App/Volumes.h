#import <Foundation/Foundation.h>
#import "Transfer.h"

// One resumable receive job. Access from a single serial queue at a time.
@interface Volumes : NSObject
@property(nonatomic,readonly) uint32_t total, saved, missing;
@property(nonatomic,readonly) BOOL complete;
@property(nonatomic,readonly) NSURL *codeURL;
@property(nonatomic,readonly) NSString *summary;
+ (NSURL *)directory;
+ (void)discard;
- (NSString *)accept:(NSData *)packet;
- (TMStatus)verify:(FILE *)file progress:(TMProgress)tick context:(void *)context;
@end
