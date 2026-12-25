#import "Scanner.h"
#import <AVFoundation/AVFoundation.h>

@interface Scanner () <AVCaptureMetadataOutputObjectsDelegate>
@property(nonatomic,strong) dispatch_queue_t queue;
@property(nonatomic,strong) AVCaptureSession *session;
@property(nonatomic,strong) AVCaptureVideoPreviewLayer *preview;
@property(nonatomic,strong) UILabel *hint;
@property(nonatomic) BOOL closed;
@end

@implementation Scanner
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.queue = dispatch_queue_create("TransferMate.camera", DISPATCH_QUEUE_SERIAL);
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
    self.hint.text = @"\nScan a TransferMate QR code\n";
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
        UIInterfaceOrientation o = UIApplication.sharedApplication.statusBarOrientation;
        if (o != UIInterfaceOrientationUnknown) c.videoOrientation = (AVCaptureVideoOrientation)o;
    }
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    dispatch_async(self.queue, ^{
        if (!self.session.inputs.count) {
            AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
            AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:nil] : nil;
            AVCaptureMetadataOutput *output = [AVCaptureMetadataOutput new];
            if (!input || ![self.session canAddInput:input]) { [self showError]; return; }
            [self.session addInput:input];
            if (![self.session canAddOutput:output]) { [self showError]; return; }
            [self.session addOutput:output];
            if (![output.availableMetadataObjectTypes containsObject:AVMetadataObjectTypeQRCode]) {
                [self showError]; return;
            }
            [output setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
            output.metadataObjectTypes = @[AVMetadataObjectTypeQRCode];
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
    AVCaptureSession *session = self.session;
    dispatch_async(self.queue, ^{ [session stopRunning]; });
}
- (void)cancel {
    self.closed = YES;
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)metadataOutput:(AVCaptureMetadataOutput *)output didOutputMetadataObjects:(NSArray<__kindof AVMetadataObject *> *)objects fromConnection:(AVCaptureConnection *)connection {
    if (self.closed) return;
    for (AVMetadataMachineReadableCodeObject *item in objects) {
        NSString *value = item.stringValue;
        if (![value hasPrefix:@"TM2."] && ![value hasPrefix:@"TM1."]) continue;
        self.closed = YES;
        void (^onCode)(NSString *) = self.onCode;
        [self dismissViewControllerAnimated:YES completion:^{ if (onCode) onCode(value); }];
        return;
    }
    if (objects.count) self.hint.text = @"\nLook for a TransferMate code.\n";
}
@end
