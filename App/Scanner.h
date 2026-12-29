#import <UIKit/UIKit.h>

@interface Scanner : UIViewController
@property(nonatomic, copy) void (^onCode)(NSString *);
@property(nonatomic, copy) void (^onVolumes)(void);
@property(nonatomic, copy) void (^onStop)(void);
@property(nonatomic, copy) void (^onGlyph)(NSData *);
@end
