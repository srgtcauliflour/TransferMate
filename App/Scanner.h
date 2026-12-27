#import <UIKit/UIKit.h>

@interface Scanner : UIViewController
@property(nonatomic, copy) void (^onCode)(NSString *);
@property(nonatomic, copy) void (^onGlyph)(NSData *);
@end
