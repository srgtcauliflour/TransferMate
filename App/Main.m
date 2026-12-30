#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreImage/CoreImage.h>
#import "Transfer.h"
#import "Glyph.h"
#import "Volumes.h"
#import "Scanner.h"
#import <AVFoundation/AVFoundation.h>

static const NSUInteger inlineLimit = 256 * 1024;
static NSString *sizeText(uint64_t bytes) {
    return [NSByteCountFormatter stringFromByteCount:(int64_t)bytes countStyle:NSByteCountFormatterCountStyleFile];
}
static UIColor *blue(void) {
    if (@available(iOS 13, *)) {
        return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark ?
                [UIColor colorWithRed:.44 green:.76 blue:1 alpha:1] :
                [UIColor colorWithRed:.04 green:.29 blue:.75 alpha:1];
        }];
    }
    return [UIColor colorWithRed:.04 green:.29 blue:.75 alpha:1];
}
static UIColor *ink(void) {
    if (@available(iOS 13, *)) return UIColor.labelColor;
    return UIColor.blackColor;
}
static NSURL *workFolder(void) {
    return [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:@"TransferMate" isDirectory:YES];
}
static void cleanUp(void) {
    [NSFileManager.defaultManager removeItemAtURL:workFolder() error:nil];
}
static UIImage *makeQR(NSString *code) {
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [filter setValue:[code dataUsingEncoding:NSASCIIStringEncoding] forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *image = filter.outputImage;
    if (!image) return nil;
    image = [image imageByApplyingTransform:CGAffineTransformMakeScale(6, 6)];
    CGImageRef cg = [[CIContext contextWithOptions:nil] createCGImage:image fromRect:image.extent];
    if (!cg) return nil;
    UIImage *result = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return result;
}

@interface TransferController : UIViewController <UIDocumentPickerDelegate, UITextViewDelegate>
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIStackView *stack;
@property(nonatomic,strong) UITextView *input;
@property(nonatomic,strong) UIProgressView *bar;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) NSURL *result;
@property(nonatomic,copy) NSString *code;
@property(nonatomic,weak) UIDocumentPickerViewController *activePicker;
@property(nonatomic) BOOL restoring;
@property(nonatomic) BOOL useCore;
@property(nonatomic) NSUInteger payloadSize;
@property(nonatomic) uint32_t parts;
@property(nonatomic,strong) Volumes *incoming;
@property(atomic) BOOL cancelled;
@property(nonatomic) CFTimeInterval lastUpdate;
@end

@implementation TransferController
- (void)viewDidLoad {
    [super viewDidLoad];
    cleanUp();
    self.view.backgroundColor = UIColor.whiteColor;
    if (@available(iOS 13, *)) self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.scroll = [UIScrollView new];
    self.scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:self.scroll];
    self.stack = [UIStackView new];
    self.stack.axis = UILayoutConstraintAxisVertical;
    self.stack.spacing = 14;
    self.stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scroll addSubview:self.stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *frame = self.scroll.frameLayoutGuide, *content = self.scroll.contentLayoutGuide;
    NSLayoutConstraint *width = [self.stack.widthAnchor constraintEqualToAnchor:frame.widthAnchor constant:-48];
    width.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [self.scroll.leftAnchor constraintEqualToAnchor:safe.leftAnchor],
        [self.scroll.rightAnchor constraintEqualToAnchor:safe.rightAnchor],
        [self.scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [content.widthAnchor constraintEqualToAnchor:frame.widthAnchor],
        [self.stack.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        width, [self.stack.widthAnchor constraintLessThanOrEqualToConstant:500],
        [self.stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:30],
        [self.stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-30]
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self home];
}
- (void)keyboard:(NSNotification *)note {
    CGRect rect = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat cover = MAX(0, CGRectGetMaxY(self.scroll.frame) - CGRectGetMinY(rect));
    self.scroll.contentInset = UIEdgeInsetsMake(0, 0, cover, 0);
    if (cover && self.input.isFirstResponder) {
        [self.scroll scrollRectToVisible:[self.input convertRect:CGRectInset(self.input.bounds, 0, -36) toView:self.scroll] animated:YES];
    }
}
- (UILabel *)label:(NSString *)text style:(UIFontTextStyle)style {
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    l.font = [UIFont preferredFontForTextStyle:style];
    l.adjustsFontForContentSizeCategory = YES;
    l.textColor = ink();
    l.text = text;
    [self.stack addArrangedSubview:l];
    return l;
}
- (void)startPage:(NSString *)title detail:(NSString *)detail {
    [self.view endEditing:YES];
    self.input = nil;
    for (UIView *v in self.stack.arrangedSubviews) [v removeFromSuperview];
    self.scroll.contentOffset = CGPointZero;
    UILabel *heading = [self label:title style:UIFontTextStyleLargeTitle];
    heading.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleLargeTitle] scaledFontForFont:[UIFont boldSystemFontOfSize:32]];
    heading.accessibilityTraits |= UIAccessibilityTraitHeader;
    UILabel *subtitle = [self label:detail style:UIFontTextStyleBody];
    if (@available(iOS 13, *)) subtitle.textColor = UIColor.secondaryLabelColor;
    [self.stack setCustomSpacing:26 afterView:subtitle];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, heading);
}
- (UIButton *)button:(NSString *)title primary:(BOOL)primary action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    b.titleLabel.adjustsFontForContentSizeCategory = YES;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = .6;
    b.contentEdgeInsets = UIEdgeInsetsMake(14,12,14,12);
    b.backgroundColor = primary ? [UIColor colorWithRed:.045 green:.30 blue:.78 alpha:1] : [blue() colorWithAlphaComponent:.10];
    [b setTitleColor:primary ? UIColor.whiteColor : blue() forState:UIControlStateNormal];
    b.layer.cornerRadius = 13;
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.stack addArrangedSubview:b];
    return b;
}
- (void)home {
    cleanUp();
    self.code = nil;
    self.result = nil;
    self.useCore = NO;
    self.payloadSize = 0;
    self.parts = 0;
    self.incoming = nil;
    [self startPage:@"TransferMate" detail:@"Select one file and tap Open, or share it from Files to TransferMate. Both phones can stay offline."];
    [self label:@"Send a file" style:UIFontTextStyleTitle2];
    UIButton *open = [self button:@"Choose file for TransferMate 0.3+" primary:YES action:@selector(choose:)];
    open.tag = 1;
    UIButton *legacy = [self button:@"Choose file for older versions" primary:NO action:@selector(choose:)];
    legacy.tag = 2;
    [self.stack setCustomSpacing:24 afterView:legacy];
    [self label:@"Receive a file" style:UIFontTextStyleTitle2];
    Volumes *saved = [Volumes new];
    if (saved.total) {
        [self label:saved.summary style:UIFontTextStyleSubheadline];
        if (saved.complete) [self button:@"Restore saved parts" primary:YES action:@selector(restoreParts)];
        [self button:@"Discard saved parts" primary:NO action:@selector(discardParts)];
    }
    [self button:@"Scan QR or CauliGlyph" primary:YES action:@selector(scan)];
    [self button:@"Open a text file" primary:NO action:@selector(choose:)];
    self.input = [UITextView new];
    self.input.delegate = self;
    self.input.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightRegular];
    self.input.textColor = ink();
    self.input.backgroundColor = [blue() colorWithAlphaComponent:.065];
    self.input.layer.cornerRadius = 12;
    self.input.textContainerInset = UIEdgeInsetsMake(12, 8, 12, 8);
    self.input.autocorrectionType = UITextAutocorrectionTypeNo;
    self.input.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.input.smartQuotesType = UITextSmartQuotesTypeNo;
    self.input.smartDashesType = UITextSmartDashesTypeNo;
    self.input.smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
    self.input.spellCheckingType = UITextSpellCheckingTypeNo;
    self.input.keyboardType = UIKeyboardTypeASCIICapable;
    self.input.accessibilityLabel = @"Enter the complete TransferMate code";
    [self.input.heightAnchor constraintEqualToConstant:94].active = YES;
    UIToolbar *toolbar = [UIToolbar new];
    [toolbar sizeToFit];
    toolbar.items = @[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],
                      [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self.input action:@selector(resignFirstResponder)]];
    self.input.inputAccessoryView = toolbar;
    [self label:@"Paste or type the code below." style:UIFontTextStyleSubheadline];
    [self.stack addArrangedSubview:self.input];
    [self button:@"Restore from code" primary:NO action:@selector(pasted)];
}
- (void)message:(NSString *)title detail:(NSString *)detail {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (BOOL)textView:(UITextView *)view shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if (view.text.length - range.length + text.length <= inlineLimit) return YES;
    [self message:@"Use a text file" detail:@"For long codes, save the entire code as plain text and tap Open a text file."];
    return NO;
}
- (void)scan {
    [self.view endEditing:YES];
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    if (status == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (granted) [self showScanner];
                else [self cameraDenied];
            });
        }];
    } else if (status == AVAuthorizationStatusAuthorized) {
        [self showScanner];
    } else {
        [self cameraDenied];
    }
}
- (void)cameraDenied {
    [self message:@"Camera access is off" detail:@"Allow camera access for TransferMate in iPhone Settings to scan. You can still enter a code or open a text file."];
}
- (void)discardParts {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Discard saved parts?"
        message:@"You’ll need to scan these parts again." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Discard" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [Volumes discard];
        [self home];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)restoreParts {
    self.incoming = [Volumes new];
    if (!self.incoming.complete) { [self home]; return; }
    self.restoring = YES;
    [self prepare:self.incoming.codeURL local:YES];
}
- (void)showScanner {
    Scanner *scanner = [Scanner new];
    scanner.modalPresentationStyle = UIModalPresentationFullScreen;
    __weak TransferController *weakSelf = self;
    scanner.onCode = ^(NSString *code) {
        TransferController *controller = weakSelf;
        controller.input.text = code;
        [controller pasted];
    };
    scanner.onStop = ^{
        NSString *previous = weakSelf.input.text;
        [weakSelf home];
        weakSelf.input.text = previous;
    };
    scanner.onVolumes = ^{ [weakSelf restoreParts]; };
    scanner.onGlyph = ^(NSData *payload) { [weakSelf restoreGlyph:payload]; };
    [self presentViewController:scanner animated:YES completion:nil];
}
- (void)restoreGlyph:(NSData *)payload {
    self.restoring = YES;
    NSURL *url = [workFolder() URLByAppendingPathComponent:@"received.txt"];
    [self startPage:@"Checking frames" detail:@"Rebuilding the code on this iPhone…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        [NSFileManager.defaultManager createDirectoryAtURL:workFolder() withIntermediateDirectories:YES
            attributes:@{NSFileProtectionKey:NSFileProtectionComplete} error:nil];
        FILE *file = fopen(url.fileSystemRepresentation,"wbx");
        TMStatus status = file ? glyph_unpack(payload.bytes,payload.length,file) : TM_IO;
        if (file && fclose(file)) status = TM_IO;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (status != TM_OK) {
                [self home];
                [self message:@"Couldn’t restore CauliGlyph" detail:status == TM_INVALID ?
                    @"This is not a TransferMate file." : @"Check storage and try again."];
            } else {
                [self prepare:url local:YES];
            }
        });
    });
}
- (void)playGlyph {
    GlyphPlayer *player = [GlyphPlayer new];
    player.codeURL = self.result;
    player.payloadSize = self.payloadSize;
    player.parts = self.parts;
    player.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:player animated:YES completion:nil];
}
- (UIDocumentPickerViewController *)importPicker {
    UIDocumentPickerViewController *picker;
    if (@available(iOS 14, *)) {
        picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:NO];
    } else {
        picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data"] inMode:UIDocumentPickerModeImport];
    }
    // Files shows selection marks and an explicit Open button. The
    // delegate still enforces a single file per transfer.
    if (@available(iOS 14, *)) picker.allowsMultipleSelection = YES;
    // Let Files use its system presentation and native selection controls.
    if (@available(iOS 13, *)) picker.modalPresentationStyle = UIModalPresentationAutomatic;
    picker.delegate = self;
    return picker;
}
- (void)choose:(UIButton *)button {
    if (self.presentedViewController || self.activePicker) return;
    [self.view endEditing:YES];
    self.useCore = button.tag == 1;
    self.restoring = button.tag == 0;
    UIDocumentPickerViewController *picker = [self importPicker];
    self.activePicker = picker;
    [self presentViewController:picker animated:YES completion:nil];
}
// A provider may finish its callback before UIKit finishes closing Files.
// Finish dismissal before starting work or presenting errors. Consume once.
- (void)finishPicker:(UIDocumentPickerViewController *)picker urls:(NSArray<NSURL *> *)urls cancelled:(BOOL)cancelled {
    if (!picker || picker != self.activePicker) return;
    self.activePicker = nil;
    picker.delegate = nil;
    void (^ready)(void) = ^{
        if (cancelled) return;
        if (urls.count>1) {
            [self message:@"Choose one file" detail:@"Select just one file in Files, then tap Open."];
            return;
        }
        NSURL *url = urls.firstObject;
        if (!url.isFileURL) {
            [self message:@"No file received" detail:@"Pick a downloaded file in On My iPhone, or share it from Files to TransferMate."];
            return;
        }
        // Modern Files supplies a scoped URL. Only older import pickers
        // supply an app-owned copy that may be removed after reading.
        if (@available(iOS 14, *)) [self prepare:url local:NO];
        else [self prepare:url local:YES];
    };
    if (picker.isBeingDismissed && picker.transitionCoordinator) {
        BOOL queued = [picker.transitionCoordinator animateAlongsideTransition:nil
            completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                dispatch_async(dispatch_get_main_queue(), ready);
            }];
        if (queued) return;
    }
    if (self.presentedViewController == picker && !picker.isBeingDismissed) {
        [picker dismissViewControllerAnimated:YES completion:ready];
    } else {
        dispatch_async(dispatch_get_main_queue(), ready);
    }
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self finishPicker:picker urls:urls cancelled:NO];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentAtURL:(NSURL *)url {
    [self finishPicker:picker urls:(url ? @[url] : @[]) cancelled:NO];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)picker {
    [self finishPicker:picker urls:@[] cancelled:YES];
}
- (BOOL)receiveFile:(NSURL *)url {
    [self loadViewIfNeeded];
    if (!url.isFileURL || self.presentedViewController || self.activePicker || !self.input) return NO;
    // Files > Share is an explicit send, even if the file itself contains a code.
    self.useCore = YES;
    self.restoring = NO;
    [self prepare:url local:NO];
    return YES;
}
- (void)pasted {
    NSString *value = [self.input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!value.length) {
        [self.input becomeFirstResponder];
        return;
    }
    self.restoring = YES;
    NSURL *url = [workFolder() URLByAppendingPathComponent:@"input.txt"];
    if (![NSFileManager.defaultManager createDirectoryAtURL:workFolder() withIntermediateDirectories:YES attributes:nil error:nil] ||
        ![value writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        [self message:@"Couldn’t read the code" detail:@"Check the available space on your iPhone."];
        return;
    }
    [self prepare:url local:YES];
}
// Only remove copies that belong to the app. Never delete the original
// selected in Files, including when a provider returns an unexpected URL.
static BOOL temporaryInput(NSURL *url, BOOL imported) {
    NSURL *tmp = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *inbox = [documents URLByAppendingPathComponent:@"Inbox" isDirectory:YES];
    NSString *path = url.URLByResolvingSymlinksInPath.URLByStandardizingPath.path;
    for (NSURL *folder in (imported ? @[tmp,inbox] : @[inbox])) {
        NSString *root = folder.URLByResolvingSymlinksInPath.URLByStandardizingPath.path;
        if ([path hasPrefix:[root stringByAppendingString:@"/"]]) return YES;
    }
    return NO;
}
- (void)prepare:(NSURL *)url local:(BOOL)local {
    NSString *previous = self.input.text;
    self.cancelled = NO;
    self.lastUpdate = 0;
    [self startPage:self.restoring ? @"Reading code" : @"Creating code" detail:@"Keep TransferMate open until this finishes."];
    self.bar = [UIProgressView new];
    self.bar.progressTintColor = blue();
    [self.stack addArrangedSubview:self.bar];
    self.status = [self label:[NSString stringWithFormat:@"Opening %@…", url.lastPathComponent] style:UIFontTextStyleSubheadline];
    [self button:@"Cancel" primary:NO action:@selector(cancel)];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __block NSString *problem = nil;
        __block NSURL *out = nil;
        void (^read)(NSURL *) = ^(NSURL *file) {
            @autoreleasepool {
                NSURL *written = nil;
                problem = [self process:file output:&written];
                out = written;
            }
        };
        BOOL disposable = temporaryInput(url,local);
        if (local || disposable) {
            // Import mode already gives us a stable local copy. No second
            // coordination request or provider round trip is needed.
            read(url);
        } else {
            BOOL scoped = [url startAccessingSecurityScopedResource];
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
            NSError *error = nil;
            [coordinator coordinateReadingItemAtURL:url options:0 error:&error byAccessor:read];
            if (scoped) [url stopAccessingSecurityScopedResource];
            if (!out && error) problem = error.localizedDescription;
        }
        if (disposable) {
            NSNumber *regular = nil;
            [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
            if (regular.boolValue) [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            if (self.cancelled || problem || !out) {
                [self home];
                self.input.text = previous;
                if (!self.cancelled) [self message:@"Couldn’t finish" detail:problem ?: @"Try a different file."];
                return;
            }
            self.result = out;
            [self finished];
        });
    });
}
- (void)cancel {
    self.cancelled = YES;
    self.status.text = @"Cancelling…";
}
static bool progress(void *context, uint64_t done, uint64_t total) {
    TransferController *controller = (__bridge TransferController *)context;
    if (controller.cancelled) return false;
    if (!total) return true;
    CFTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now - controller.lastUpdate >= .12) {
        controller.lastUpdate = now;
        dispatch_async(dispatch_get_main_queue(), ^{
            controller.bar.progress = (float)((double)done / total);
            if (!controller.cancelled)
                controller.status.text = [NSString stringWithFormat:@"%@ of %@", sizeText(done), sizeText(total)];
        });
    }
    return true;
}
- (BOOL)confirmExpansion:(uint64_t)bytes {
    // Called only on the worker queue. The file stays coordinated until the decision.
    dispatch_semaphore_t answer = dispatch_semaphore_create(0);
    __block BOOL allowed = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.cancelled) { dispatch_semaphore_signal(answer); return; }
        NSString *question = [NSString stringWithFormat:@"This short code declares a %@ file. Restore it only if you expect that size.", sizeText(bytes)];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Large file" message:question preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
            self.cancelled = YES;
            dispatch_semaphore_signal(answer);
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            allowed = YES;
            dispatch_semaphore_signal(answer);
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    dispatch_semaphore_wait(answer, DISPATCH_TIME_FOREVER);
    return allowed;
}
- (NSString *)process:(NSURL *)file output:(NSURL * __autoreleasing *)output {
    NSNumber *regular = nil, *length = nil;
    [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
    [file getResourceValue:&length forKey:NSURLFileSizeKey error:nil];
    if (!regular.boolValue || !length) return @"Choose an individual file saved on this iPhone.";
    NSURL *folder = [workFolder() URLByAppendingPathComponent:@"out" isDirectory:YES];
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:@{NSFileProtectionKey:NSFileProtectionComplete} error:nil])
        return @"Unable to create a temporary folder.";
    FILE *source = fopen(file.fileSystemRepresentation, "rb");
    if (!source) return @"Couldn’t read the file. Save a local copy in On My iPhone and try again.";
    NSString *bad = @"The code is incomplete or damaged. Check the characters and their case, then try again.";
    NSString *space = @"Unable to read or write the whole file. Check free space and try again.";
    NSString *name = @"TransferMate.txt";
    NSDictionary *storage = [NSFileManager.defaultManager attributesOfFileSystemForPath:folder.path error:nil];
    uint64_t freeBytes = [storage[NSFileSystemFreeSize] unsignedLongLongValue];
    const uint64_t reserve = 16u*1024u*1024u;
    TMInfo info = {0};
    if (self.restoring) {
        if (self.incoming) {
            TMStatus checked = [self.incoming verify:source progress:progress context:(__bridge void *)self];
            if (checked!=TM_OK) {
                fclose(source);
                return checked==TM_INVALID ? @"The saved transfer failed its checksum. Discard the saved parts and scan again." : space;
            }
            rewind(source);
        }
        if (cc_tm_inspect(source, &info) != TM_OK) { fclose(source); return bad; }
        rewind(source);
        name = [NSString stringWithUTF8String:info.name];
        if (!name || ![name.lastPathComponent isEqualToString:name] ||
            [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
            fclose(source); return @"The code has an invalid filename.";
        }
        TMInfo raw;
        BOOL plain = tm_inspect(source,&raw) == TM_OK;
        rewind(source);
        uint64_t available = freeBytes > reserve ? freeBytes-reserve : 0;
        // TC2 can simultaneously hold packed records and restored bytes.
        if (!freeBytes || info.size > (plain ? available : (available/201)*100)) {
            fclose(source); return @"There isn’t enough free space to restore this file.";
        }
        if (info.size > 67108864 && length.unsignedLongLongValue < info.size / 10 &&
            ![self confirmExpansion:info.size]) { fclose(source); return nil; }
    }
    NSURL *result = [folder URLByAppendingPathComponent:name isDirectory:NO];
    FILE *dest = fopen(result.fileSystemRepresentation, "wbx");
    if (!dest) { fclose(source); return space; }
    TMStatus status;
    if (self.restoring) {
        uint64_t limit = info.size;
        status = transfer_decode(source, dest, &info, limit, progress, (__bridge void *)self);
        if (status == TM_OK && (limit != info.size || strcmp(name.UTF8String, info.name))) status = TM_INVALID;
    } else {
        // Use the original stream path if the comparison would risk filling storage.
        uint64_t available = freeBytes > reserve ? freeBytes-reserve : 0;
        BOOL trial = self.useCore && length.unsignedLongLongValue <= available/4;
        status = transfer_encode(source, dest, file.lastPathComponent.UTF8String, trial, progress, (__bridge void *)self);
    }
    fclose(source);
    if (fclose(dest)) status = TM_IO;
    if (status == TM_INVALID || status == TM_LIMIT) return self.restoring ? bad : @"Rename the file without slashes, colons or control characters and try again.";
    if (status != TM_OK) return space;
    *output = result;
    return nil;
}
- (void)finished {
    NSNumber *length = nil;
    [self.result getResourceValue:&length forKey:NSURLFileSizeKey error:nil];
    if (self.restoring) {
        [self startPage:@"File restored" detail:@"The checksum matches. Save a copy before tapping Done."];
        [self label:self.result.lastPathComponent style:UIFontTextStyleHeadline];
        [self label:sizeText(length.unsignedLongLongValue) style:UIFontTextStyleBody];
        [self button:@"Save to Files" primary:YES action:@selector(save)];
    } else {
        NSString *count = [NSNumberFormatter localizedStringFromNumber:length numberStyle:NSNumberFormatterDecimalStyle];
        NSString *hint = length.unsignedLongLongValue <= 160 ? @"Fits in one standard SMS." : @"Too long for one SMS.";
        [self startPage:@"Code ready" detail:[NSString stringWithFormat:@"%@ characters. %@ Anyone with the full code can restore the file.", count, hint]];
        FILE *check = fopen(self.result.fileSystemRepresentation,"rb");
        char prefix[4] = {0};
        unsigned mode = 0;
        if (check && fread(prefix,1,4,check)==4)
            mode = !memcmp(prefix,"TC1.",4) ? 1 : !memcmp(prefix,"TC2.",4) ? 2 : 0;
        if (check) fclose(check);
        if (mode) [self label:@"CauliCore shortened this code. Use TransferMate 0.3 or later to restore it." style:UIFontTextStyleSubheadline];
        self.payloadSize = glyph_size(length.unsignedIntegerValue,mode);
        if (self.payloadSize && self.useCore) {
            NSUInteger frames = (self.payloadSize+2259)/2260;
            if (frames > 1) frames += (frames+4)/5;
            NSString *title = frames == 1 ? @"Show CauliGlyph" :
                [NSString stringWithFormat:@"Show CauliGlyph · %lu frames",(unsigned long)frames];
            [self button:title primary:YES action:@selector(playGlyph)];
        } else if (self.useCore) {
            self.parts = tg_parts(length.unsignedLongLongValue,mode);
            if (self.parts) {
                [self button:[NSString stringWithFormat:@"Show CauliGlyph · %u parts",self.parts]
                    primary:YES action:@selector(playGlyph)];
                unsigned minutes = (unsigned)(((uint64_t)self.parts*24+59)/60);
                [self label:[NSString stringWithFormat:@"Both phones need 0.4+. Allow about %u h %02u min per pass at 4 fps, plus retries. Tap the speed to try a faster rate. If parts are missed, slow down and use Go to part.",minutes/60,minutes%60] style:UIFontTextStyleSubheadline];
            } else {
                [self label:@"Above the 65 GiB optical payload limit. Save the text file instead." style:UIFontTextStyleSubheadline];
            }
        }
        if (length && length.unsignedLongLongValue <= inlineLimit) {
            self.code = [NSString stringWithContentsOfURL:self.result encoding:NSASCIIStringEncoding error:nil];
        }
        if (self.code.length) {
            UITextView *preview = [UITextView new];
            preview.editable = NO;
            preview.font = [UIFont fontWithName:@"Menlo" size:15];
            preview.textColor = ink();
            preview.backgroundColor = [blue() colorWithAlphaComponent:.065];
            preview.layer.cornerRadius = 12;
            preview.text = self.code.length > 2048 ? [[self.code substringToIndex:2048] stringByAppendingString:@"…"] : self.code;
            preview.selectable = self.code.length <= 2048;
            [preview.heightAnchor constraintEqualToConstant:104].active = YES;
            [self.stack addArrangedSubview:preview];
            [self button:@"Copy full code" primary:YES action:@selector(copyCode:)];
            [self button:@"Share text" primary:NO action:@selector(share:)];
        }
        [self button:@"Save text to Files" primary:!self.code.length action:@selector(save)];
        if (self.code.length && self.code.length <= 800) {
            UIImage *qr = makeQR(self.code);
            if (qr) {
                UIView *paper = [UIView new];
                paper.backgroundColor = UIColor.whiteColor;
                UIImageView *image = [[UIImageView alloc] initWithImage:qr];
                image.translatesAutoresizingMaskIntoConstraints = NO;
                image.layer.magnificationFilter = kCAFilterNearest;
                image.layer.minificationFilter = kCAFilterNearest;
                image.isAccessibilityElement = YES;
                image.accessibilityLabel = @"QR code containing the complete text";
                [paper addSubview:image];
                NSLayoutConstraint *width = [image.widthAnchor constraintEqualToConstant:290];
                width.priority = 999;
                [NSLayoutConstraint activateConstraints:@[
                    width, [image.widthAnchor constraintLessThanOrEqualToAnchor:paper.widthAnchor constant:-52],
                    [image.heightAnchor constraintEqualToAnchor:image.widthAnchor],
                    [image.topAnchor constraintEqualToAnchor:paper.topAnchor constant:26],
                    [image.bottomAnchor constraintEqualToAnchor:paper.bottomAnchor constant:-26],
                    [image.centerXAnchor constraintEqualToAnchor:paper.centerXAnchor]
                ]];
                [self.stack addArrangedSubview:paper];
                [self label:@"On the other iPhone, tap Scan QR or CauliGlyph in TransferMate." style:UIFontTextStyleFootnote];
            }
        }
    }
    [self button:@"Done" primary:NO action:@selector(done)];
}
- (void)done {
    if (self.incoming) [Volumes discard];
    [self home];
}
- (void)copyCode:(UIButton *)sender {
    [UIPasteboard.generalPasteboard setItems:@[@{@"public.utf8-plain-text":self.code}]
                                    options:@{UIPasteboardOptionLocalOnly:@YES}];
    [sender setTitle:@"Copied" forState:UIControlStateNormal];
}
- (void)share:(UIButton *)sender {
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[self.code] applicationActivities:nil];
    sheet.popoverPresentationController.sourceView = sender;
    sheet.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)save {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithURL:self.result inMode:UIDocumentPickerModeExportToService];
    [self presentViewController:picker animated:YES completion:nil];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    if (@available(iOS 13, *)) return YES;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [TransferController new];
    [self.window makeKeyAndVisible];
    return YES;
}
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options {
    TransferController *controller = (TransferController *)self.window.rootViewController;
    return [controller receiveFile:url];
}
@end

// UIKit supplies a scene-specific window for presentation and Files on
// iOS 13+. The app delegate still owns window and openURL on iOS 12.
API_AVAILABLE(ios(13.0))
@interface TransferScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation TransferScene
- (void)openFiles:(NSSet<UIOpenURLContext *> *)contexts {
    TransferController *controller = (TransferController *)self.window.rootViewController;
    for (UIOpenURLContext *context in contexts) {
        if ([controller receiveFile:context.URL]) break;
    }
}
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [TransferController new];
    [self.window makeKeyAndVisible];
    [self openFiles:options.URLContexts];
}
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    [self openFiles:contexts];
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
