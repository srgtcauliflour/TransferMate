#import "Glyph.h"
#import "Transfer.h"

@interface GlyphPlayer ()
@property(nonatomic,strong) dispatch_queue_t queue;
@property(nonatomic,strong) Glyph *sender;
@property(nonatomic,strong) UIImageView *symbol;
@property(nonatomic,strong) UILabel *hint;
@property(nonatomic,strong) UIButton *pause;
@property(nonatomic) BOOL playing, closed, busy;
@property(nonatomic) NSUInteger next, count;
@end

@implementation GlyphPlayer
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.whiteColor;
    self.queue = dispatch_queue_create("TransferMate.playback", DISPATCH_QUEUE_SERIAL);
    self.symbol = [UIImageView new];
    self.symbol.contentMode = UIViewContentModeScaleAspectFit;
    self.symbol.layer.magnificationFilter = kCAFilterNearest;
    self.symbol.layer.minificationFilter = kCAFilterNearest;
    self.symbol.translatesAutoresizingMaskIntoConstraints = NO;
    self.hint = [UILabel new];
    self.hint.translatesAutoresizingMaskIntoConstraints = NO;
    self.hint.numberOfLines = 0;
    self.hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.hint.textAlignment = NSTextAlignmentCenter;
    self.hint.textColor = UIColor.blackColor;
    self.hint.text = @"Preparing CauliGlyph…";
    self.pause = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.pause setTitle:@"Pause" forState:UIControlStateNormal];
    [self.pause addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    self.pause.enabled = NO;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"Close" forState:UIControlStateNormal];
    [close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[self.pause,close]];
    row.distribution = UIStackViewDistributionFillEqually;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.tintColor = [UIColor colorWithRed:.04 green:.29 blue:.75 alpha:1];
    [self.view addSubview:self.hint];
    [self.view addSubview:self.symbol];
    [self.view addSubview:row];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [row.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [row.heightAnchor constraintEqualToConstant:48],
        [row.widthAnchor constraintEqualToAnchor:safe.widthAnchor],
        [row.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.hint.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],
        [self.hint.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.hint.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-24],
        [self.symbol.topAnchor constraintEqualToAnchor:self.hint.bottomAnchor constant:6],
        [self.symbol.bottomAnchor constraintEqualToAnchor:row.topAnchor constant:-6],
        [self.symbol.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-12],
        [self.symbol.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor]
    ]];
    [self.hint setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    dispatch_async(self.queue, ^{
        @autoreleasepool {
            NSMutableData *packet = [NSMutableData dataWithLength:self.payloadSize];
            FILE *f = fopen(self.codeURL.fileSystemRepresentation,"rb");
            BOOL ok = f && glyph_pack(f,packet.mutableBytes,packet.length)==TM_OK;
            if (f) fclose(f);
            self.sender = [Glyph new];
            ok = ok && [self.sender start:packet];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.closed) return;
                if (!ok) { self.hint.text = @"Couldn’t prepare frames. Save the text instead."; return; }
                self.count = self.sender.count;
                self.playing = YES;
                self.pause.enabled = self.count > 1;
                self.pause.hidden = self.count == 1;
                [self advance];
            });
        }
    });
}
- (void)toggle {
    self.playing = !self.playing;
    [self.pause setTitle:self.playing ? @"Pause" : @"Play" forState:UIControlStateNormal];
    if (self.playing) [self advance];
}
- (void)advance {
    if (!self.playing || self.closed || self.busy) return;
    self.busy = YES;
    NSUInteger index = self.next;
    dispatch_async(self.queue, ^{
        @autoreleasepool {
            UIImage *image = [self.sender frame:index];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.closed) return;
                if (!image) {
                    self.hint.text = @"Couldn’t display frame. Save the text instead.";
                    self.pause.enabled = NO;
                    return;
                }
                if (self.playing) {
                    self.symbol.image = image;
                    self.hint.text = [NSString stringWithFormat:@"Scan with TransferMate 0.3+  ·  %lu / %lu",
                                      (unsigned long)index+1,(unsigned long)self.count];
                    self.next = (index+1)%self.count;
                }
                if (self.count > 1) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/4),dispatch_get_main_queue(),^{
                        self.busy = NO;
                        [self advance];
                    });
                }
            });
        }
    });
}
- (void)close {
    self.closed = YES;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end
