#import <UIKit/UIKit.h>

@interface Scanner : UIViewController
@property(nonatomic, copy) void (^onCode)(NSString *);
@end
