// Compiled into the simulator test executable only.
#import "../App/Main.m"
#import "Optics.h"

@interface SmokeTest : NSObject
@end
@implementation SmokeTest
+ (void)load {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(launch:)
                                                 name:UISceneDidActivateNotification object:nil];
}
+ (void)launch:(NSNotification *)note {
    if (![[((UIScene *)note.object) delegate] isKindOfClass:TransferScene.class]) return;
    [NSNotificationCenter.defaultCenter removeObserver:self name:UISceneDidActivateNotification object:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
        TransferScene *delegate = (TransferScene *)[(UIScene *)note.object delegate];
        TransferController *vc = (TransferController *)delegate.window.rootViewController;
        [vc loadViewIfNeeded];
        NSString *sample = @"TM1.FAloZWxsby50eHQAQmVhbSBtZSB1cCwgU2NvdHR5IQqhzfUUDJqiSbm5xuoBo0Zw";
        vc.input.text = sample;
        [vc pasted];
        [self waitFor:vc sample:sample attempts:300];
    });
}
+ (NSData *)receiveImage:(UIImage *)image reader:(Glyph *)reader {
    if (!image) return nil;
    CGImageRef cg = image.CGImage;
    NSData *data = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(cg)));
    return [reader readRGBA:data width:CGImageGetWidth(cg) height:CGImageGetHeight(cg)];
}
+ (NSString *)integration:(TransferController *)vc directory:(NSString *)documents {
    for (int trial=0; trial<3; trial++) {
        @autoreleasepool {
            [vc home];
            UIDocumentPickerViewController *picker = [vc importPicker];
            if (picker.delegate != vc || !picker.allowsMultipleSelection ||
                picker.documentPickerMode != UIDocumentPickerModeOpen) return @"Missing explicit Files confirmation";
            vc.activePicker = picker;
            [vc documentPickerWasCancelled:picker];
            if (vc.activePicker || !vc.input) return @"Picker cancellation failed";
            vc.useCore = YES;
            vc.restoring = NO;
            NSURL *file = [NSURL fileURLWithPath:[documents stringByAppendingPathComponent:@"demo.bin"]];
            NSMutableData *input = [NSMutableData dataWithLength:trial==2 ? CC_TM_MAX+1 : trial ? 9001 : 131072];
            uint32_t seed=13;
            for (NSUInteger i=0;i<input.length;i++) {
                seed ^= seed<<13; seed ^= seed>>17; seed ^= seed<<5;
                ((uint8_t *)input.mutableBytes)[i] = trial==1 ? (uint8_t)seed : (uint8_t)(i+i/1048576);
            }
            if (![input writeToURL:file atomically:YES]) return @"Test input failed";
            NSURL *url = nil;
            NSString *err = [vc process:file output:&url];
            if (err || !url) return err ?: @"No code";
            vc.result = url;
            [vc finished];
            if (![vc.code hasPrefix:trial==2 ? @"TC2." : trial ? @"TM2." : @"TC1."]) return @"Wrong code selection";
            NSMutableData *packet = [NSMutableData dataWithLength:vc.payloadSize];
            FILE *text = fopen(url.fileSystemRepresentation,"rb");
            if (!text || glyph_pack(text,packet.mutableBytes,packet.length)!=TM_OK) return @"Packing failed";
            fclose(text);
            Glyph *sender = [Glyph new], *reader = [Glyph new];
            if (!reader || ![sender start:packet] || sender.count!=(trial==1 ? 5 : 1)) return @"JS start failed";
            NSData *restored = nil;
            for (NSUInteger n=sender.count;n>0;n--) {
                if (trial==1 && n==3) continue; // Drop a data frame, keep CP1.
                UIImage *frame = [sender frame:n-1];
                restored = [self receiveImage:frame reader:reader];
                if (n>1 && (restored || [self receiveImage:frame reader:reader]))
                    return @"Duplicate or incomplete frame failed";
            }
            if (![packet isEqual:restored]) return @"CC1 reconstruction failed";
            if (!trial) {
                // Raise the black marker level above the native threshold.
                // The original full reader must still recognise the payload.
                UIImage *image = [sender frame:0];
                if (!image) return @"Missing image";
                CGImageRef cg = CGImageRetain(image.CGImage);
                NSMutableData *dim = [CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(cg))) mutableCopy];
                CGImageRelease(cg);
                uint8_t *p = dim.mutableBytes;
                for (NSUInteger j=0;j<dim.length;j+=4) {
                    if (!p[j] && !p[j+1] && !p[j+2]) p[j]=p[j+1]=p[j+2]=90;
                }
                uint8_t cells[TM_SYMBOLS];
                if (tm_sample(p,TM_SIDE,TM_SIDE,cells) ||
                    ![packet isEqual:[reader readRGBA:dim width:TM_SIDE height:TM_SIDE]])
                    return @"Full-image fallback failed";
            }
            [vc home];
            NSURL *code = [NSURL fileURLWithPath:[documents stringByAppendingPathComponent:@"incoming.txt"]];
            FILE *incoming = fopen(code.fileSystemRepresentation,"wb");
            if (!incoming || glyph_unpack(restored.bytes,restored.length,incoming)!=TM_OK || fclose(incoming))
                return @"TG1 unwrap failed";
            vc.restoring = YES;
            NSURL *original = nil;
            err = [vc process:code output:&original];
            if (err || ![original.lastPathComponent isEqual:@"demo.bin"] ||
                ![input isEqual:[NSData dataWithContentsOfURL:original]]) return err ?: @"Wrong output";
        }
    }
    [vc home];
    [Volumes discard];
    NSURL *file = [NSURL fileURLWithPath:[documents stringByAppendingPathComponent:@"parts.bin"]];
    NSMutableData *input = [NSMutableData dataWithLength:TG2_BODY+128];
    arc4random_buf(input.mutableBytes,input.length);
    if (![input writeToURL:file atomically:YES]) return @"Multipart input failed";
    NSURL *url = nil;
    vc.restoring = NO;
    NSString *err = [vc process:file output:&url];
    if (err || !url) return err ?: @"No multipart code";
    FILE *text = fopen(url.fileSystemRepresentation,"rb");
    TGPlan plan;
    if (!text || tg_plan(text,&plan,NULL,NULL)!=TM_OK || plan.parts!=2) return @"Wrong part count";
    Volumes *job = [Volumes new];
    for (int i=1;i>=0;i--) {
        NSMutableData *packet = [NSMutableData dataWithLength:tg_size(&plan,i)];
        if (tg_pack(text,&plan,i,packet.mutableBytes)!=TM_OK) return @"Part packing failed";
        if (i==1) {
            Glyph *sender = [Glyph new], *reader = [Glyph new];
            if (![sender start:packet] || sender.count!=1) return @"Part rendering failed";
            NSData *scanned = [self receiveImage:[sender frame:0] reader:reader];
            if (![scanned isEqual:packet] || [job accept:scanned]) return @"Part capture failed";
            job = [Volumes new];
            if (job.saved!=1 || job.complete || job.missing!=0) return @"Progress reload failed";
            ((uint8_t *)packet.mutableBytes)[32]^=1;
            if (![job accept:packet]) return @"Foreign part accepted";
            ((uint8_t *)packet.mutableBytes)[32]^=1;
        }
        if ([job accept:packet] || job.saved!=(uint32_t)(2-i)) return @"Part write failed";
    }
    fclose(text);
    [vc home];
    vc.incoming = [Volumes new];
    vc.restoring = YES;
    NSURL *restored = nil;
    err = [vc process:vc.incoming.codeURL output:&restored];
    if (err || ![restored.lastPathComponent isEqual:@"parts.bin"] ||
        ![input isEqual:[NSData dataWithContentsOfURL:restored]]) return err ?: @"Multipart restore failed";
    [vc done];
    if ([Volumes new].total) return @"Saved parts retained after Done";
    return @"PASS";
}
+ (void)waitForShare:(TransferController *)vc report:(NSString *)report attempts:(int)n {
    if (vc.code.length || !n) {
        NSString *answer = [vc.code hasPrefix:@"TM2."] && vc.useCore && !vc.restoring ? @"PASS" : @"Files import failed";
        [answer writeToFile:report atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC/10), dispatch_get_main_queue(), ^{
        [self waitForShare:vc report:report attempts:n-1];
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
        // A real local copy delivered over the single-URL delegate route.
        UIDocumentPickerViewController *picker = [vc importPicker];
        vc.activePicker = picker;
        [picker.delegate documentPicker:picker didPickDocumentAtURL:file];
        [vc documentPicker:picker didPickDocumentsAtURLs:@[file]]; // second callback must be ignored
    } else if (vc.result && !vc.restoring) {
        NSString *fixture = [documents stringByAppendingPathComponent:@"hello.txt"];
        if (![[NSString stringWithContentsOfFile:fixture encoding:NSUTF8StringEncoding error:nil] isEqualToString:@"Beam me up, Scotty!\n"]) {
            [@"Source was modified" writeToFile:report atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        NSString *answer = [vc.code isEqualToString:@"TM2.Glgm#i+BChlk*/MVc,yhKj-6Tl\"X.ya'G\"(lk;CZ0AbVkEEb:976(\"lAs\"LG"] && makeQR(vc.code) ? [self integration:vc directory:documents] : @"Encode failed";
        if ([answer isEqual:@"PASS"]) {
            [vc home];
            TransferScene *delegate = (TransferScene *)vc.view.window.windowScene.delegate;
            // Stand-in for the system URL context. The scene, dispatch and
            // coordinated read routes are the ones in the packaged app.
            NSURLRequest *context = [NSURLRequest requestWithURL:[NSURL fileURLWithPath:fixture]];
            [delegate scene:vc.view.window.windowScene openURLContexts:(id)[NSSet setWithObject:context]];
            [self waitForShare:vc report:report attempts:150];
            return;
        }
        [answer writeToFile:report atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC/10), dispatch_get_main_queue(), ^{
        [self waitFor:vc sample:sample attempts:n-1];
    });
}
@end
