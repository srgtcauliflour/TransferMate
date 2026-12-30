#import "Glyph.h"
#import <QuartzCore/QuartzCore.h>
#import "Transfer.h"

@interface GlyphPlayer ()
@property(nonatomic,strong) dispatch_queue_t queue;
@property(nonatomic,strong) Glyph *sender;
@property(nonatomic,strong) UIImageView *symbol;
@property(nonatomic,strong) UILabel *hint;
@property(nonatomic,strong) UIButton *pause;
@property(nonatomic) BOOL playing, busy;
@property(nonatomic) NSUInteger fps;
@property(nonatomic) CFTimeInterval shownAt;
@property(atomic) BOOL closed;
@property(nonatomic) uint32_t part, generation;
@property(nonatomic,strong) UIButton *jump, *speed;
@property(nonatomic) NSUInteger next, count;
@end

@implementation GlyphPlayer {
    TGPlan _plan;
    uint32_t _loaded;
}
static bool stillOpen(void *context, uint64_t pos, uint64_t length) {
    return !((__bridge GlyphPlayer *)context).closed;
}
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
    NSMutableArray *buttons = [NSMutableArray arrayWithObject:self.pause];
    if (self.parts) {
        self.jump = [UIButton buttonWithType:UIButtonTypeSystem];
        [self.jump setTitle:@"Go to part" forState:UIControlStateNormal];
        self.jump.titleLabel.adjustsFontSizeToFitWidth = YES;
        [self.jump addTarget:self action:@selector(jumpToPart) forControlEvents:UIControlEventTouchUpInside];
        self.jump.enabled = NO;
        [buttons addObject:self.jump];
    }
    self.fps = 4;
    self.speed = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.speed setTitle:@"4 fps" forState:UIControlStateNormal];
    self.speed.accessibilityHint = @"Cycle through 4, 8, 12 and 16 frames per second";
    [self.speed addTarget:self action:@selector(rate) forControlEvents:UIControlEventTouchUpInside];
    [buttons addObject:self.speed];
    [buttons addObject:close];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:buttons];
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
            FILE *f = fopen(self.codeURL.fileSystemRepresentation,"rb");
            BOOL ok = NO;
            self.sender = [Glyph new];
            if (f && self.parts) {
                ok = tg_plan(f,&self->_plan,stillOpen,(__bridge void *)self)==TM_OK &&
                     self->_plan.parts==self.parts && self.sender;
            } else if (f) {
                NSMutableData *packet = [NSMutableData dataWithLength:self.payloadSize];
                ok = glyph_pack(f,packet.mutableBytes,packet.length)==TM_OK && [self.sender start:packet];
            }
            if (f) fclose(f);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.closed) return;
                if (!ok) { self.hint.text = @"Couldn’t prepare frames. Save the text instead."; return; }
                self.count = self.parts ? 96 : self.sender.count;
                self.jump.enabled = YES;
                self.playing = YES;
                self.pause.enabled = self.count > 1;
                self.pause.hidden = self.count == 1;
                self.speed.hidden = self.count == 1;
                [self advance];
            });
        }
    });
}
- (void)rate {
    self.fps = self.fps==16 ? 4 : self.fps+4;
    [self.speed setTitle:[NSString stringWithFormat:@"%lu fps",(unsigned long)self.fps]
                forState:UIControlStateNormal];
}
- (void)jumpToPart {
    BOOL resume = self.playing;
    self.playing = NO;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Go to part"
        message:[NSString stringWithFormat:@"Enter the number needed by the receiver (1–%u).",self.parts]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        self.playing = resume;
        [self advance];
    }]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Play" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSInteger target = weakAlert.textFields.firstObject.text.integerValue;
        if (target>=1 && target<=self.parts) {
            self.generation++;
            self.shownAt = 0;
            self.part = (uint32_t)target-1;
            self.next = 0;
            self.playing = YES;
            [self.pause setTitle:@"Pause" forState:UIControlStateNormal];
        } else {
            self.playing = resume;
        }
        [self advance];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
// Called only on the playback queue. The JS engine retains one part.
- (BOOL)loadPart:(uint32_t)part {
    if (!self.parts || _loaded==part+1) return YES;
    NSMutableData *data = [NSMutableData dataWithLength:tg_size(&_plan,part)];
    FILE *f = fopen(self.codeURL.fileSystemRepresentation,"rb");
    BOOL ok = f && tg_pack(f,&_plan,part,data.mutableBytes)==TM_OK;
    if (f) fclose(f);
    if (!ok || ![self.sender start:data]) return NO;
    _loaded=part+1;
    return YES;
}
- (void)toggle {
    self.playing = !self.playing;
    [self.pause setTitle:self.playing ? @"Pause" : @"Play" forState:UIControlStateNormal];
    if (self.playing) [self advance];
}
// Render exactly one image ahead while the previous frame is visible.
// Slow devices extend a frame instead of skipping unsent data.
- (void)advance {
    if (!self.playing || self.closed || self.busy) return;
    self.busy = YES;
    NSUInteger index = self.next;
    uint32_t part = self.part, generation = self.generation;
    CFTimeInterval deadline = self.shownAt + 1.0/self.fps;
    dispatch_async(self.queue, ^{
        @autoreleasepool {
            UIImage *image = [self loadPart:part] ? [self.sender frame:index] : nil;
            NSUInteger count = self.sender.count;
            double delay = MAX(0.0,deadline-CACurrentMediaTime());
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                self.busy = NO;
                if (self.closed || !self.playing) return;
                if (generation!=self.generation) { [self advance]; return; }
                if (!image || !count) {
                    self.hint.text = @"Couldn’t display frame. Save the text instead.";
                    self.pause.enabled = NO;
                    self.playing = NO;
                    return;
                }
                self.symbol.image = image;
                self.shownAt = CACurrentMediaTime();
                self.count = count;
                self.hint.text = self.parts ?
                    [NSString stringWithFormat:@"Part %u of %u · Frame %lu of %lu",part+1,self.parts,
                     (unsigned long)index+1,(unsigned long)count] :
                    [NSString stringWithFormat:@"Scan with TransferMate 0.3+  ·  %lu / %lu",
                     (unsigned long)index+1,(unsigned long)count];
                self.next = (index+1)%count;
                if (self.parts && !self.next) self.part = (part+1)%self.parts;
                if (self.parts || count>1) [self advance];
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
