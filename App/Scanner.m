#import "Scanner.h"
#import "Glyph.h"
#import "Volumes.h"
#import <AVFoundation/AVFoundation.h>

@interface Scanner () <AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate>
@property(nonatomic,strong) dispatch_queue_t queue;
@property(nonatomic,strong) AVCaptureSession *session;
@property(nonatomic,strong) AVCaptureVideoPreviewLayer *preview;
@property(nonatomic,strong) UILabel *hint;
@property(atomic) BOOL closed;
@property(nonatomic,strong) dispatch_queue_t processing;
@property(nonatomic,strong) Glyph *reader;
@property(nonatomic) BOOL collecting;
@property(nonatomic,strong) Volumes *volumes;
@property(nonatomic,strong) UIButton *cancelButton;
@end

@implementation Scanner
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.queue = dispatch_queue_create("TransferMate.camera", DISPATCH_QUEUE_SERIAL);
    self.processing = dispatch_queue_create("TransferMate.glyph-camera", DISPATCH_QUEUE_SERIAL);
    self.session = [AVCaptureSession new];
    self.preview = [AVCaptureVideoPreviewLayer layerWithSession:self.session];
    self.preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [self.view.layer addSublayer:self.preview];

    self.hint = [UILabel new];
    self.hint.translatesAutoresizingMaskIntoConstraints = NO;
    self.hint.numberOfLines = 0;
    self.hint.textAlignment = NSTextAlignmentCenter;
    self.hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.hint.adjustsFontForContentSizeCategory = YES;
    self.hint.textColor = UIColor.whiteColor;
    self.hint.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.68];
    self.hint.text = @"\nCentre the entire QR code or CauliGlyph\n";
    [self.view addSubview:self.hint];
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.translatesAutoresizingMaskIntoConstraints = NO;
    cancel.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.7];
    cancel.layer.cornerRadius = 22;
    [cancel setTitle:@"Cancel" forState:UIControlStateNormal];
    [cancel setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [cancel addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:cancel];
    self.cancelButton = cancel;
    self.volumes = [Volumes new];
    if (self.volumes.total && !self.volumes.complete) {
        self.hint.text = self.volumes.summary;
        [cancel setTitle:@"Pause scan" forState:UIControlStateNormal];
    }
    UILayoutGuide *guide = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.hint.topAnchor constraintEqualToAnchor:guide.topAnchor constant:12],
        [self.hint.leftAnchor constraintEqualToAnchor:guide.leftAnchor constant:18],
        [self.hint.rightAnchor constraintEqualToAnchor:guide.rightAnchor constant:-18],
        [cancel.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-16],
        [cancel.centerXAnchor constraintEqualToAnchor:guide.centerXAnchor],
        [cancel.widthAnchor constraintGreaterThanOrEqualToConstant:128],
        [cancel.heightAnchor constraintGreaterThanOrEqualToConstant:48]
    ]];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.preview.frame = self.view.bounds;
    AVCaptureConnection *c = self.preview.connection;
    if (c.isVideoOrientationSupported) {
        UIInterfaceOrientation o;
        if (@available(iOS 13, *)) o = self.view.window.windowScene.interfaceOrientation;
        else o = UIApplication.sharedApplication.statusBarOrientation;
        if (o != UIInterfaceOrientationUnknown) c.videoOrientation = (AVCaptureVideoOrientation)o;
    }
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    dispatch_async(self.queue, ^{
        if (!self.session.inputs.count) {
            AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
            AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:nil] : nil;
            AVCaptureMetadataOutput *output = [AVCaptureMetadataOutput new];
            if (!input || ![self.session canAddInput:input]) { [self showError]; return; }
            [self.session addInput:input];
            if ([self.session canSetSessionPreset:AVCaptureSessionPreset1280x720])
                self.session.sessionPreset = AVCaptureSessionPreset1280x720;
            if (![self.session canAddOutput:output]) { [self showError]; return; }
            [self.session addOutput:output];
            if (![output.availableMetadataObjectTypes containsObject:AVMetadataObjectTypeQRCode]) {
                [self showError]; return;
            }
            [output setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
            output.metadataObjectTypes = @[AVMetadataObjectTypeQRCode];
            AVCaptureVideoDataOutput *video = [AVCaptureVideoDataOutput new];
            video.alwaysDiscardsLateVideoFrames = YES;
            video.videoSettings = @{(__bridge id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};
            self.reader = [Glyph new];
            if (self.reader && [self.session canAddOutput:video]) {
                [self.session addOutput:video];
                [video setSampleBufferDelegate:self queue:self.processing];
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    self.hint.text = @"Camera supports QR only in this session.";
                });
            }
        }
        [self.session startRunning];
        dispatch_async(dispatch_get_main_queue(), ^{ [self.view setNeedsLayout]; });
    });
}
- (void)showError {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.hint.text = @"\nCamera unavailable. You can still enter the code by hand.\n";
    });
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    AVCaptureSession *session = self.session;
    dispatch_async(self.queue, ^{ [session stopRunning]; });
}
- (void)cancel {
    self.closed = YES;
    // Wait for an in-flight disk write before reloading the home screen.
    dispatch_async(self.processing, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [self dismissViewControllerAnimated:YES completion:self.onStop];
        });
    });
}
- (void)metadataOutput:(AVCaptureMetadataOutput *)output didOutputMetadataObjects:(NSArray<__kindof AVMetadataObject *> *)objects fromConnection:(AVCaptureConnection *)connection {
    if (self.closed || self.collecting) return;
    for (AVMetadataMachineReadableCodeObject *item in objects) {
        NSString *value = item.stringValue;
        if (![value hasPrefix:@"TC2."] && ![value hasPrefix:@"TC1."] && ![value hasPrefix:@"TM2."] && ![value hasPrefix:@"TM1."]) continue;
        self.closed = YES;
        void (^onCode)(NSString *) = self.onCode;
        [self dismissViewControllerAnimated:YES completion:^{ if (onCode) onCode(value); }];
        return;
    }
    if (objects.count) self.hint.text = @"\nLook for a TransferMate code.\n";
}

// The native camera is landscape by default. CC1 tries all four rotations.
// Copy the centre square before running JS so the capture buffer is unlocked.
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample fromConnection:(AVCaptureConnection *)connection {
    if (self.closed) return;
    @autoreleasepool {
        CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample);
        if (!buffer || CVPixelBufferGetPixelFormatType(buffer) != kCVPixelFormatType_32BGRA) return;
        size_t w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer);
        size_t side = MIN(MIN(w,h),1080);
        if (side < 220 || CVPixelBufferLockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly)) return;
        size_t stride = CVPixelBufferGetBytesPerRow(buffer);
        const uint8_t *src = CVPixelBufferGetBaseAddress(buffer);
        NSMutableData *pixels = [NSMutableData dataWithLength:side*side*4];
        uint8_t *dst = pixels.mutableBytes;
        for (size_t y=0;y<side;++y) {
            const uint8_t *row = src + (y+(h-side)/2)*stride + 4*((w-side)/2);
            for (size_t x=0;x<side;++x,row+=4,dst+=4) {
                dst[0]=row[2]; dst[1]=row[1]; dst[2]=row[0]; dst[3]=255;
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly);
        NSUInteger before = self.reader.received;
        NSData *payload = [self.reader readRGBA:pixels width:side height:side];
        NSString *issue = self.reader.issue;
        NSUInteger got = self.reader.received, count = self.reader.count;
        BOOL multipart = payload.length>=3 && !memcmp(payload.bytes,"TG2",3);
        if (multipart) {
            issue = [self.volumes accept:payload];
            payload = nil;
        }
        // Ignore repeated camera samples of the same screen frame.
        if (!payload && !issue && !multipart && got==before) return;
        BOOL complete = multipart && !issue && self.volumes.complete;
        NSString *summary = self.volumes.total && !self.volumes.complete ? self.volumes.summary : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.closed) return;
            if (complete) {
                self.closed = YES;
                [self dismissViewControllerAnimated:YES completion:self.onVolumes];
                return;
            }
            if (payload) {
                self.closed = YES;
                void (^callback)(NSData *) = self.onGlyph;
                [self dismissViewControllerAnimated:YES completion:^{ if (callback) callback(payload); }];
                return;
            }
            self.collecting = got > 0;
            if (summary) {
                [self.cancelButton setTitle:@"Pause scan" forState:UIControlStateNormal];
                self.hint.text = issue ?: (got ? [NSString stringWithFormat:@"%@\n%lu of %lu frames",
                    summary,(unsigned long)got,(unsigned long)count] : summary);
                return;
            }
            self.hint.text = issue ?: [NSString stringWithFormat:@"\n%lu of %lu frames · Keep scanning\n",
                (unsigned long)got,(unsigned long)count];
        });
    }
}
@end
