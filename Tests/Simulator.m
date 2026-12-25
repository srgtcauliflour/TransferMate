// Compiled into the simulator test executable only.
#import "../App/Main.m"

@interface SmokeTest : NSObject
@end
@implementation SmokeTest
+ (void)load {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(launch:)
                                                 name:UIApplicationDidFinishLaunchingNotification object:nil];
}
+ (void)launch:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        AppDelegate *delegate = (AppDelegate *)UIApplication.sharedApplication.delegate;
        TransferController *vc = (TransferController *)delegate.window.rootViewController;
        [vc loadViewIfNeeded];
        NSString *sample = @"TM1.FAloZWxsby50eHQAQmVhbSBtZSB1cCwgU2NvdHR5IQqhzfUUDJqiSbm5xuoBo0Zw";
        vc.input.text = sample;
        [vc pasted];
        [self waitFor:vc sample:sample attempts:300];
    });
}
+ (void)waitFor:(TransferController *)vc sample:(NSString *)sample attempts:(int)n {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *report = [documents stringByAppendingPathComponent:@"smoke.txt"];
    if (!n) {
        [@"Timed out" writeToFile:report atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    if (vc.result && vc.restoring) {
        NSString *text = [NSString stringWithContentsOfURL:vc.result encoding:NSUTF8StringEncoding error:nil];
        if (![text isEqualToString:@"Beam me up, Scotty!\n"] || ![vc.result.lastPathComponent isEqualToString:@"hello.txt"]) {
            [@"Restore failed" writeToFile:report atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        NSURL *file = [NSURL fileURLWithPath:[documents stringByAppendingPathComponent:@"hello.txt"]];
        [fm copyItemAtURL:vc.result toURL:file error:nil];
        [vc home];
        vc.restoring = NO;
        [vc prepare:file local:YES];
    } else if (vc.result && !vc.restoring) {
        NSString *answer = [vc.code isEqualToString:@"TM2.Glgm#i+BChlk*/MVc,yhKj-6Tl\"X.ya'G\"(lk;CZ0AbVkEEb:976(\"lAs\"LG"] && makeQR(vc.code) ? @"PASS" : @"Encode failed";
        [answer writeToFile:report atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC/10), dispatch_get_main_queue(), ^{
        [self waitFor:vc sample:sample attempts:n-1];
    });
}
@end
