#import <AppKit/AppKit.h>
#import <Security/Security.h>

static NSString *const KeychainService = @"com.tuaran.codex-model-switcher.deepseek";

static NSString *KeychainAccount(void) { return NSUserName(); }

static NSData *ReadDeepSeekKey(void) {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: KeychainService,
        (__bridge id)kSecAttrAccount: KeychainAccount(),
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) return nil;
    return CFBridgingRelease(result);
}

static BOOL SaveDeepSeekKey(NSString *key, NSError **error) {
    NSData *data = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *identity = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: KeychainService,
        (__bridge id)kSecAttrAccount: KeychainAccount(),
    };
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)identity,
                                    (__bridge CFDictionaryRef)@{(__bridge id)kSecValueData:data});
    if (status == errSecItemNotFound) {
        NSMutableDictionary *item = [identity mutableCopy];
        item[(__bridge id)kSecValueData] = data;
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    if (status != errSecSuccess && error) {
        *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
    }
    return status == errSecSuccess;
}

static void RemoveDeepSeekKey(void) {
    NSDictionary *identity = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: KeychainService,
        (__bridge id)kSecAttrAccount: KeychainAccount(),
    };
    SecItemDelete((__bridge CFDictionaryRef)identity);
}

static void ExportKeyToLaunchd(NSData *data) {
    if (data.length == 0) return;
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[@"-c", @"IFS= read -r value; /bin/launchctl setenv DEEPSEEK_API_KEY \"$value\""];
    NSPipe *input = [NSPipe pipe];
    task.standardInput = input;
    if ([task launchAndReturnError:NULL]) {
        [input.fileHandleForWriting writeData:data];
        [input.fileHandleForWriting writeData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding]];
        [input.fileHandleForWriting closeFile];
        [task waitUntilExit];
    }
}

typedef NS_ENUM(NSInteger, ProviderMode) {
    ProviderModeGPT = 0,
    ProviderModeHybrid = 1,
    ProviderModeDeepSeek = 2,
};

static NSString *ConfigPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@".codex/config.toml"];
}

static NSString *ModelsPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@".codex/models.json"];
}

static NSString *ModeSlug(ProviderMode mode) {
    switch (mode) {
        case ProviderModeHybrid: return @"hybrid";
        case ProviderModeDeepSeek: return @"deepseek";
        case ProviderModeGPT: return @"gpt";
    }
    return @"gpt";
}

static NSString *ModeShortLabel(ProviderMode mode) {
    switch (mode) {
        case ProviderModeHybrid: return @"GPT+DS";
        case ProviderModeDeepSeek: return @"DS";
        case ProviderModeGPT: return @"GPT";
    }
    return @"GPT";
}

static NSString *ModeDisplayName(ProviderMode mode) {
    switch (mode) {
        case ProviderModeHybrid: return @"GPT-5.6 · DeepSeek Subagent";
        case ProviderModeDeepSeek: return @"DeepSeek · Chat";
        case ProviderModeGPT: return @"OpenAI · GPT-5.6 Sol";
    }
    return @"OpenAI · GPT-5.6 Sol";
}

static NSColor *ColorFromHex(int hex) {
    return [NSColor colorWithSRGBRed:((hex >> 16) & 0xFF) / 255.0
                               green:((hex >> 8) & 0xFF) / 255.0
                                blue:(hex & 0xFF) / 255.0
                               alpha:1.0];
}

static NSColor *ModeColor(ProviderMode mode) {
    switch (mode) {
        case ProviderModeHybrid: return ColorFromHex(0x7B2CBF);
        case ProviderModeDeepSeek: return ColorFromHex(0x2E6BFF);
        case ProviderModeGPT: return ColorFromHex(0xFF2E97);
    }
    return ColorFromHex(0x2D2A4A);
}

static NSString *ModeEmoji(ProviderMode mode) {
    switch (mode) {
        case ProviderModeHybrid: return @"⚡";
        case ProviderModeDeepSeek: return @"🦄";
        case ProviderModeGPT: return @"🤖";
    }
    return @"✨";
}

static NSString *MarkerPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@".codex/provider-mode"];
}

static ProviderMode CurrentProvider(NSError **error) {
    NSString *config = [NSString stringWithContentsOfFile:ConfigPath()
                                                  encoding:NSUTF8StringEncoding
                                                     error:error];
    if (config == nil) {
        return ProviderModeGPT;
    }

    for (NSString *rawLine in [config componentsSeparatedByCharactersInSet:
                                NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:
                           NSCharacterSet.whitespaceCharacterSet];
        if ([line hasPrefix:@"["]) {
            break;
        }
        if ([line isEqualToString:@"model_provider = \"deepseek\""]) {
            return ProviderModeDeepSeek;
        }
    }
    NSString *marker = [NSString stringWithContentsOfFile:MarkerPath()
                                                  encoding:NSUTF8StringEncoding
                                                     error:NULL];
    if ([[marker stringByTrimmingCharactersInSet:
           NSCharacterSet.whitespaceAndNewlineCharacterSet]
         isEqualToString:@"hybrid"]) {
        return ProviderModeHybrid;
    }
    return ProviderModeGPT;
}

static NSError *SwitcherError(NSString *message) {
    return [NSError errorWithDomain:@"com.tuaran.codex-provider-menu"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL RunSwitch(ProviderMode mode, NSError **error) {
    NSString *script = [NSBundle.mainBundle pathForResource:@"codex-provider-switch"
                                                     ofType:nil];
    if (script == nil) {
        if (error != NULL) {
            *error = SwitcherError(@"应用资源不完整，请重新构建或下载此工具。");
        }
        return NO;
    }

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[script, ModeSlug(mode)];

    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;

    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        if (error != NULL) {
            *error = launchError;
        }
        return NO;
    }

    [task waitUntilExit];
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    NSString *output = [[NSString alloc] initWithData:data
                                             encoding:NSUTF8StringEncoding];
    output = [output stringByTrimmingCharactersInSet:
              NSCharacterSet.whitespaceAndNewlineCharacterSet];

    if (task.terminationStatus != 0) {
        if (error != NULL) {
            *error = SwitcherError(
                output.length > 0 ? output : @"切换失败，配置没有通过校验。"
            );
        }
        return NO;
    }
    return YES;
}

static void ShowAlert(NSString *title, NSString *message, NSAlertStyle style) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = style;
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:@"好"];
    [alert runModal];
}

@interface GradientBackgroundView : NSView
@end

@implementation GradientBackgroundView

- (void)drawRect:(NSRect)dirtyRect {
    NSGradient *gradient = [[NSGradient alloc] initWithColorsAndLocations:
        ColorFromHex(0xFFD9EE), 0.0,
        ColorFromHex(0xD9D1FF), 0.5,
        ColorFromHex(0xB8F2FF), 1.0,
        nil];
    [gradient drawInRect:self.bounds angle:115.0];

    NSArray *spots = @[
        @[@0.88, @0.18, @110.0],
        @[@0.08, @0.82, @130.0],
        @[@0.58, @0.96, @85.0],
        @[@0.24, @0.10, @60.0],
        @[@0.45, @0.28, @34.0],
    ];
    for (NSArray *spot in spots) {
        CGFloat cx = [spot[0] doubleValue] * NSWidth(self.bounds);
        CGFloat cy = [spot[1] doubleValue] * NSHeight(self.bounds);
        CGFloat radius = [spot[2] doubleValue];
        [[NSColor colorWithWhite:1.0 alpha:0.32] setFill];
        NSBezierPath *circle =
            [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(cx - radius, cy - radius, radius * 2, radius * 2)];
        [circle fill];
    }
}

@end

@interface DopamineButton : NSButton
@property(nonatomic, strong) NSColor *startColor;
@property(nonatomic, strong) NSColor *endColor;
@property(nonatomic, strong) NSColor *textColor;
@end

@implementation DopamineButton

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.bordered = NO;
        self.bezelStyle = NSBezelStyleRegularSquare;
        self.focusRingType = NSFocusRingTypeNone;
        self.font = [NSFont systemFontOfSize:15 weight:NSFontWeightHeavy];
        self.textColor = [NSColor whiteColor];
    }
    return self;
}

- (void)setTitle:(NSString *)title {
    [super setTitle:title];
    [self updateAttributedTitle];
}

- (void)setTextColor:(NSColor *)textColor {
    _textColor = textColor;
    [self updateAttributedTitle];
}

- (void)updateAttributedTitle {
    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.22];
    shadow.shadowOffset = NSMakeSize(0, -1);
    shadow.shadowBlurRadius = 1.5;
    NSDictionary *attributes = @{
        NSForegroundColorAttributeName: self.textColor,
        NSFontAttributeName: [NSFont systemFontOfSize:15 weight:NSFontWeightHeavy],
        NSShadowAttributeName: shadow,
    };
    self.attributedTitle =
        [[NSAttributedString alloc] initWithString:self.title attributes:attributes];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *path =
        [NSBezierPath bezierPathWithRoundedRect:self.bounds
                                        xRadius:16.0
                                        yRadius:16.0];
    NSGradient *gradient;
    if (self.isHighlighted) {
        NSColor *darkStart =
            [self.startColor blendedColorWithFraction:0.22 ofColor:[NSColor blackColor]];
        NSColor *darkEnd =
            [self.endColor blendedColorWithFraction:0.22 ofColor:[NSColor blackColor]];
        gradient = [[NSGradient alloc] initWithStartingColor:darkStart
                                                  endingColor:darkEnd];
    } else {
        gradient = [[NSGradient alloc] initWithStartingColor:self.startColor
                                                  endingColor:self.endColor];
    }
    [gradient drawInBezierPath:path angle:45.0];
    [[NSColor colorWithWhite:1.0 alpha:0.75] setStroke];
    path.lineWidth = 1.5;
    [path stroke];
    [super drawRect:dirtyRect];
}

@end

static NSString *FormatTokenCount(unsigned long long value) {
    if (value >= 1000000000ULL) {
        return [NSString stringWithFormat:@"%.3fB", value / 1000000000.0];
    }
    if (value >= 1000000ULL) {
        return [NSString stringWithFormat:@"%.1fM", value / 1000000.0];
    }
    if (value >= 1000ULL) {
        return [NSString stringWithFormat:@"%.1fK", value / 1000.0];
    }
    return [NSString stringWithFormat:@"%llu", value];
}

@interface UsageChartView : NSView
@property(nonatomic, assign) unsigned long long realTokens;
@property(nonatomic, assign) unsigned long long syntheticTokens;
@property(nonatomic, assign) unsigned long long totalTokens;
@property(nonatomic, assign) unsigned long long minimumTokens;
@property(nonatomic, assign) unsigned long long maximumTokens;
@property(nonatomic, copy) NSString *dateLabel;
@property(nonatomic, copy) NSString *errorMessage;
@property(nonatomic, assign) BOOL loading;
- (void)showLoading;
- (void)updateWithSummary:(NSDictionary *)summary;
- (void)showError:(NSString *)message;
@end

@implementation UsageChartView

- (BOOL)isFlipped {
    return YES;
}

- (void)showLoading {
    self.loading = YES;
    self.errorMessage = nil;
    [self setNeedsDisplay:YES];
}

- (void)updateWithSummary:(NSDictionary *)summary {
    self.loading = NO;
    self.errorMessage = nil;
    self.realTokens = [summary[@"real_tokens"] unsignedLongLongValue];
    self.syntheticTokens = [summary[@"synthetic_tokens"] unsignedLongLongValue];
    self.totalTokens = [summary[@"total_tokens"] unsignedLongLongValue];
    self.minimumTokens = [summary[@"min_tokens"] unsignedLongLongValue];
    self.maximumTokens = [summary[@"max_tokens"] unsignedLongLongValue];
    self.dateLabel = summary[@"date"] ?: @"今天";
    [self setNeedsDisplay:YES];
}

- (void)showError:(NSString *)message {
    self.loading = NO;
    self.errorMessage = message.length > 0 ? message : @"无法读取本地用量";
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSBezierPath *card = [NSBezierPath bezierPathWithRoundedRect:self.bounds
                                                        xRadius:18.0
                                                        yRadius:18.0];
    [[NSColor colorWithWhite:1.0 alpha:0.64] setFill];
    [card fill];
    [[NSColor colorWithWhite:1.0 alpha:0.88] setStroke];
    card.lineWidth = 1.3;
    [card stroke];

    NSDictionary *titleAttributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: ColorFromHex(0x514A73),
    };
    [@"📊 今日 Codex 本地用量" drawAtPoint:NSMakePoint(16, 12)
                              withAttributes:titleAttributes];

    if (self.loading) {
        [@"正在扫描本地会话…" drawAtPoint:NSMakePoint(16, 48)
                                withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: ColorFromHex(0x756E91),
        }];
        return;
    }
    if (self.errorMessage != nil) {
        [self.errorMessage drawInRect:NSMakeRect(16, 42, NSWidth(self.bounds) - 32, 42)
                       withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: ColorFromHex(0xC23B66),
        }];
        return;
    }

    BOOL inRange = self.totalTokens >= self.minimumTokens &&
                   self.totalTokens <= self.maximumTokens;
    NSString *total = FormatTokenCount(self.totalTokens);
    [total drawAtPoint:NSMakePoint(16, 36) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:24
                                                              weight:NSFontWeightHeavy],
        NSForegroundColorAttributeName: inRange ? ColorFromHex(0x5B2CC9)
                                                 : ColorFromHex(0xC23B66),
    }];
    NSString *status = inRange ? @"✓ 位于 4.5B–5.5B 测试区间" : @"超出测试区间";
    [status drawAtPoint:NSMakePoint(150, 43) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: inRange ? ColorFromHex(0x198A73)
                                                 : ColorFromHex(0xC23B66),
    }];

    NSRect trackRect = NSMakeRect(16, 76, NSWidth(self.bounds) - 32, 14);
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:trackRect
                                                         xRadius:7 yRadius:7];
    [ColorFromHex(0xE7E3F5) setFill];
    [track fill];

    double denominator = self.maximumTokens > 0 ? (double)self.maximumTokens : 1.0;
    double realFraction = MIN(1.0, self.realTokens / denominator);
    double totalFraction = MIN(1.0, self.totalTokens / denominator);
    NSRect syntheticRect = trackRect;
    syntheticRect.size.width = trackRect.size.width * totalFraction;
    NSBezierPath *syntheticBar = [NSBezierPath bezierPathWithRoundedRect:syntheticRect
                                                                 xRadius:7 yRadius:7];
    NSGradient *gradient = [[NSGradient alloc]
        initWithStartingColor:ColorFromHex(0xA445F2)
                  endingColor:ColorFromHex(0x19C3E6)];
    [gradient drawInBezierPath:syntheticBar angle:0];
    NSRect realRect = trackRect;
    realRect.size.width = trackRect.size.width * realFraction;
    if (realRect.size.width > 0.5) {
        NSBezierPath *realBar = [NSBezierPath bezierPathWithRoundedRect:realRect
                                                               xRadius:7 yRadius:7];
        [ColorFromHex(0xFF5B8D) setFill];
        [realBar fill];
    }

    CGFloat minimumX = NSMinX(trackRect) + trackRect.size.width *
        (self.minimumTokens / denominator);
    NSBezierPath *minimumMarker = [NSBezierPath bezierPath];
    [minimumMarker moveToPoint:NSMakePoint(minimumX, NSMinY(trackRect) - 2)];
    [minimumMarker lineToPoint:NSMakePoint(minimumX, NSMaxY(trackRect) + 2)];
    [ColorFromHex(0x514A73) setStroke];
    minimumMarker.lineWidth = 1.5;
    [minimumMarker stroke];

    NSString *details = [NSString stringWithFormat:
        @"真实 %@   ＋   合成测试 %@", FormatTokenCount(self.realTokens),
        FormatTokenCount(self.syntheticTokens)];
    [details drawAtPoint:NSMakePoint(16, 96) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:11
                                                              weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: ColorFromHex(0x625B7D),
    }];
    [@"4.5B" drawAtPoint:NSMakePoint(minimumX - 15, 96) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:9 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: ColorFromHex(0x756E91),
    }];
    NSString *maxLabel = @"5.5B";
    NSSize maxSize = [maxLabel sizeWithAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:9],
    }];
    [maxLabel drawAtPoint:NSMakePoint(NSMaxX(trackRect) - maxSize.width, 96)
           withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:9 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: ColorFromHex(0x756E91),
    }];
}

@end

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSStatusItem *statusItem;
@property(nonatomic, strong) NSMenu *providerMenu;
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSTextField *currentProviderLabel;
@property(nonatomic, strong) NSTextField *providerDescriptionLabel;
@property(nonatomic, strong) DopamineButton *gptButton;
@property(nonatomic, strong) DopamineButton *hybridButton;
@property(nonatomic, strong) DopamineButton *deepSeekButton;
@property(nonatomic, strong) UsageChartView *usageChartView;
@property(nonatomic, assign) ProviderMode selectedMode;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    // A menu-bar-only app has no regular windows, so AppKit may otherwise
    // classify it as idle and terminate it automatically shortly after launch.
    [NSProcessInfo.processInfo disableAutomaticTermination:
        @"Keep the Codex provider menu available in the menu bar"];

    pid_t ownPID = NSProcessInfo.processInfo.processIdentifier;
    for (NSRunningApplication *instance in
         [NSRunningApplication runningApplicationsWithBundleIdentifier:
          NSBundle.mainBundle.bundleIdentifier]) {
        if (instance.processIdentifier != ownPID && !instance.terminated) {
            [NSApp terminate:nil];
            return;
        }
    }

    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    ExportKeyToLaunchd(ReadDeepSeekKey());
    self.statusItem = [NSStatusBar.systemStatusBar
        statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.target = self;
    self.statusItem.button.action = @selector(showProviderMenu:);
    [self.statusItem.button sendActionOn:
        NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    [self buildWindow];
    [self refreshMenu];
    [self showMainWindow:nil];

    if ([[NSUserDefaults standardUserDefaults]
            boolForKey:@"dump-window-frame"]) {
        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
            dispatch_get_main_queue(),
            ^{
                fprintf(stdout, "WINDOW_FRAME=%s\n",
                        NSStringFromRect(self.window.frame).UTF8String);
                fflush(stdout);
                [NSApp terminate:nil];
            }
        );
    }
}

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 680, 500);
    self.window = [[NSWindow alloc]
        initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled |
                  NSWindowStyleMaskClosable |
                  NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered
        defer:NO];
    self.window.title = @"Codex 模型切换器";
    self.window.titleVisibility = NSWindowTitleHidden;
    self.window.titlebarAppearsTransparent = YES;
    self.window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    self.window.backgroundColor = NSColor.clearColor;
    self.window.releasedWhenClosed = NO;
    [self.window center];

    GradientBackgroundView *content =
        [[GradientBackgroundView alloc] initWithFrame:frame];
    self.window.contentView = content;

    NSTextField *title = [NSTextField labelWithString:@"✨ 选择今天的模型 ✨"];
    title.frame = NSMakeRect(28, 426, 624, 36);
    title.font = [NSFont systemFontOfSize:26 weight:NSFontWeightHeavy];
    title.textColor = ColorFromHex(0x2D2A4A);
    [content addSubview:title];

    self.currentProviderLabel = [NSTextField labelWithString:@"正在读取当前配置…"];
    self.currentProviderLabel.frame = NSMakeRect(28, 390, 624, 26);
    self.currentProviderLabel.font = [NSFont systemFontOfSize:18 weight:NSFontWeightHeavy];
    [content addSubview:self.currentProviderLabel];

    self.providerDescriptionLabel = [NSTextField labelWithString:
        @"切换后会验证配置，并退出和重新打开 Codex。"];
    self.providerDescriptionLabel.frame = NSMakeRect(28, 362, 624, 22);
    self.providerDescriptionLabel.textColor = ColorFromHex(0x5A5478);
    self.providerDescriptionLabel.font = [NSFont systemFontOfSize:13];
    [content addSubview:self.providerDescriptionLabel];

    self.gptButton = [[DopamineButton alloc] initWithFrame:NSMakeRect(28, 276, 200, 54)];
    self.gptButton.title = @"🤖 使用 GPT";
    self.gptButton.target = self;
    self.gptButton.action = @selector(selectGPT:);
    self.gptButton.startColor = ColorFromHex(0xFF2E97);
    self.gptButton.endColor = ColorFromHex(0xFF7A00);
    self.gptButton.frame = NSMakeRect(28, 276, 200, 52);
    [content addSubview:self.gptButton];

    self.hybridButton = [[DopamineButton alloc] initWithFrame:NSMakeRect(236, 276, 200, 52)];
    self.hybridButton.title = @"⚡ GPT + DS Subagent";
    self.hybridButton.target = self;
    self.hybridButton.action = @selector(selectHybrid:);
    self.hybridButton.startColor = ColorFromHex(0x7B2CBF);
    self.hybridButton.endColor = ColorFromHex(0x00B4FF);
    self.hybridButton.frame = NSMakeRect(236, 276, 200, 52);
    [content addSubview:self.hybridButton];

    self.deepSeekButton = [[DopamineButton alloc] initWithFrame:NSMakeRect(444, 276, 200, 52)];
    self.deepSeekButton.title = @"🦄 使用 DeepSeek";
    self.deepSeekButton.target = self;
    self.deepSeekButton.action = @selector(selectDeepSeek:);
    self.deepSeekButton.startColor = ColorFromHex(0x3A86FF);
    self.deepSeekButton.endColor = ColorFromHex(0x00E5C7);
    self.deepSeekButton.frame = NSMakeRect(444, 276, 200, 52);
    [content addSubview:self.deepSeekButton];

    DopamineButton *refresh =
        [[DopamineButton alloc] initWithFrame:NSMakeRect(28, 222, 170, 34)];
    refresh.textColor = ColorFromHex(0x2D2A4A);
    refresh.target = self;
    refresh.action = @selector(refreshStatus:);
    refresh.startColor = [NSColor whiteColor];
    refresh.endColor = ColorFromHex(0xE9E4FF);
    refresh.title = @"🔄 刷新状态与用量";
    refresh.frame = NSMakeRect(28, 222, 170, 34);
    [content addSubview:refresh];

    DopamineButton *openFolder =
        [[DopamineButton alloc] initWithFrame:NSMakeRect(210, 222, 160, 34)];
    openFolder.textColor = ColorFromHex(0x2D2A4A);
    openFolder.target = self;
    openFolder.action = @selector(openConfigFolder:);
    openFolder.startColor = [NSColor whiteColor];
    openFolder.endColor = ColorFromHex(0xFFE9F2);
    openFolder.title = @"📂 打开配置文件夹";
    openFolder.frame = NSMakeRect(210, 222, 160, 34);
    [content addSubview:openFolder];

    DopamineButton *settings =
        [[DopamineButton alloc] initWithFrame:NSMakeRect(382, 222, 170, 34)];
    settings.textColor = ColorFromHex(0x2D2A4A);
    settings.target = self;
    settings.action = @selector(showDeepSeekSettings:);
    settings.startColor = [NSColor whiteColor];
    settings.endColor = ColorFromHex(0xDDFBF5);
    settings.title = @"🔑 DeepSeek 设置";
    [content addSubview:settings];

    self.usageChartView = [[UsageChartView alloc]
        initWithFrame:NSMakeRect(28, 78, 624, 126)];
    [self.usageChartView showLoading];
    [content addSubview:self.usageChartView];

    NSTextField *warning = [NSTextField labelWithString:
        @"⚠️ 请先等待正在运行的 Codex 任务结束，再执行切换。"];
    warning.frame = NSMakeRect(28, 38, 624, 24);
    warning.textColor = ColorFromHex(0x6B6390);
    warning.font = [NSFont systemFontOfSize:12];
    [content addSubview:warning];
    [self refreshUsage];
}

- (void)showMainWindow:(id)sender {
    (void)sender;
    [self refreshMenu];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender
                    hasVisibleWindows:(BOOL)flag {
    (void)sender;
    if (!flag) {
        [self showMainWindow:nil];
    }
    return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return NO;
}

- (void)showProviderMenu:(id)sender {
    (void)sender;
    [self refreshMenu];
    [self.statusItem popUpStatusItemMenu:self.providerMenu];
}

- (void)refreshMenu {
    NSError *error = nil;
    self.selectedMode = CurrentProvider(&error);

    if (error == nil) {
        self.statusItem.button.title = ModeShortLabel(self.selectedMode);
        self.statusItem.button.toolTip = [NSString stringWithFormat:
            @"Codex Provider：%@", ModeDisplayName(self.selectedMode)];

        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [NSColor colorWithWhite:1.0 alpha:0.7];
        shadow.shadowOffset = NSMakeSize(0, -1);
        shadow.shadowBlurRadius = 1.0;
        NSDictionary *prefixAttributes = @{
            NSForegroundColorAttributeName: ColorFromHex(0x2D2A4A),
            NSFontAttributeName: [NSFont systemFontOfSize:18 weight:NSFontWeightHeavy],
            NSShadowAttributeName: shadow,
        };
        NSMutableDictionary *modeAttributes = [prefixAttributes mutableCopy];
        modeAttributes[NSForegroundColorAttributeName] = ModeColor(self.selectedMode);
        NSMutableAttributedString *status =
            [[NSMutableAttributedString alloc]
                initWithString:@"✨ 当前：" attributes:prefixAttributes];
        [status appendAttributedString:
            [[NSAttributedString alloc]
                initWithString:ModeDisplayName(self.selectedMode)
                    attributes:modeAttributes]];
        self.currentProviderLabel.attributedStringValue = status;

        self.providerDescriptionLabel.stringValue =
            @"切换后会验证配置，并退出和重新打开 Codex。";
        self.gptButton.title = self.selectedMode == ProviderModeGPT
            ? @"🤖 ✓ 使用 GPT" : @"🤖 使用 GPT";
        self.hybridButton.title = self.selectedMode == ProviderModeHybrid
            ? @"⚡ ✓ GPT + DS" : @"⚡ GPT + DS Subagent";
        self.deepSeekButton.title = self.selectedMode == ProviderModeDeepSeek
            ? @"🦄 ✓ 使用 DeepSeek" : @"🦄 使用 DeepSeek";
    } else {
        self.statusItem.button.title = @"?";
        self.statusItem.button.toolTip = @"Codex Provider 配置不可用";
        self.currentProviderLabel.stringValue = @"⚠️ 当前配置不可用";
        self.providerDescriptionLabel.stringValue = error.localizedDescription;
    }

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Codex 模型切换器"];

    NSMenuItem *showWindow = [[NSMenuItem alloc]
        initWithTitle:@"显示模型切换器"
        action:@selector(showMainWindow:)
        keyEquivalent:@""];
    showWindow.target = self;
    [menu addItem:showWindow];
    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *current = [[NSMenuItem alloc]
        initWithTitle:[NSString stringWithFormat:
            @"✨ 当前：%@ %@", ModeEmoji(self.selectedMode), ModeDisplayName(self.selectedMode)]
        action:nil
        keyEquivalent:@""];
    current.enabled = NO;
    [menu addItem:current];
    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *gpt = [[NSMenuItem alloc]
        initWithTitle:@"🤖 使用 GPT"
        action:@selector(selectGPT:)
        keyEquivalent:@""];
    gpt.target = self;
    gpt.state = self.selectedMode == ProviderModeGPT
        ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:gpt];

    NSMenuItem *hybrid = [[NSMenuItem alloc]
        initWithTitle:@"⚡ 使用 GPT + DeepSeek Subagent"
        action:@selector(selectHybrid:)
        keyEquivalent:@""];
    hybrid.target = self;
    hybrid.state = self.selectedMode == ProviderModeHybrid
        ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:hybrid];

    NSMenuItem *deepSeek = [[NSMenuItem alloc]
        initWithTitle:@"🦄 使用 DeepSeek"
        action:@selector(selectDeepSeek:)
        keyEquivalent:@""];
    deepSeek.target = self;
    deepSeek.state = self.selectedMode == ProviderModeDeepSeek
        ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:deepSeek];

    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *refresh = [[NSMenuItem alloc]
        initWithTitle:@"🔄 刷新状态与用量"
        action:@selector(refreshStatus:)
        keyEquivalent:@"r"];
    refresh.target = self;
    [menu addItem:refresh];

    NSMenuItem *openFolder = [[NSMenuItem alloc]
        initWithTitle:@"📂 打开 Codex 配置文件夹"
        action:@selector(openConfigFolder:)
        keyEquivalent:@""];
    openFolder.target = self;
    [menu addItem:openFolder];

    NSMenuItem *settings = [[NSMenuItem alloc]
        initWithTitle:@"🔑 DeepSeek API Key 设置"
        action:@selector(showDeepSeekSettings:)
        keyEquivalent:@""];
    settings.target = self;
    [menu addItem:settings];

    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *quit = [[NSMenuItem alloc]
        initWithTitle:@"👋 退出模型切换器"
        action:@selector(quitSwitcher:)
        keyEquivalent:@"q"];
    quit.target = self;
    [menu addItem:quit];

    self.providerMenu = menu;
}

- (void)selectGPT:(id)sender {
    (void)sender;
    [self requestSwitch:ProviderModeGPT];
}

- (void)selectDeepSeek:(id)sender {
    (void)sender;
    [self requestSwitch:ProviderModeDeepSeek];
}

- (void)selectHybrid:(id)sender {
    (void)sender;
    [self requestSwitch:ProviderModeHybrid];
}

- (void)refreshStatus:(id)sender {
    (void)sender;
    [self refreshMenu];
    [self refreshUsage];
}

- (void)refreshUsage {
    [self.usageChartView showLoading];
    NSString *script = [NSBundle.mainBundle pathForResource:@"codex-usage-summary"
                                                     ofType:@"py"];
    if (script == nil) {
        [self.usageChartView showError:@"应用缺少本地用量统计组件"];
        return;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
        task.arguments = @[script];
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = pipe;
        NSError *launchError = nil;
        BOOL launched = [task launchAndReturnError:&launchError];
        if (launched) {
            [task waitUntilExit];
        }
        NSData *data = launched
            ? [pipe.fileHandleForReading readDataToEndOfFile] : nil;
        NSDictionary *summary = nil;
        NSString *failure = launchError.localizedDescription;
        if (launched && task.terminationStatus == 0 && data.length > 0) {
            id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if ([parsed isKindOfClass:NSDictionary.class]) {
                summary = parsed;
            }
        }
        if (summary == nil && failure.length == 0) {
            failure = @"本地会话用量解析失败";
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (summary != nil) {
                [self.usageChartView updateWithSummary:summary];
            } else {
                [self.usageChartView showError:failure];
            }
        });
    });
}

- (void)openConfigFolder:(id)sender {
    (void)sender;
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@".codex"];
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
}

- (void)showDeepSeekSettings:(id)sender {
    (void)sender;
    BOOL exists = ReadDeepSeekKey().length > 0;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"DeepSeek API Key";
    alert.informativeText = exists
        ? @"Key 已安全保存在 macOS 钥匙串。留空不会覆盖；也可以删除。"
        : @"Key 只保存在 macOS 钥匙串，不会写入配置文件或仓库。";
    NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 360, 26)];
    field.placeholderString = @"sk-…";
    alert.accessoryView = field;
    [alert addButtonWithTitle:@"保存"];
    if (exists) [alert addButtonWithTitle:@"删除 Key"];
    [alert addButtonWithTitle:@"取消"];
    NSModalResponse response = [alert runModal];
    if (response == NSAlertFirstButtonReturn) {
        NSString *key = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (key.length < 8) {
            ShowAlert(@"没有保存", @"请输入有效的 DeepSeek API Key。", NSAlertStyleWarning);
            return;
        }
        NSError *error = nil;
        if (!SaveDeepSeekKey(key, &error)) {
            ShowAlert(@"保存失败", error.localizedDescription, NSAlertStyleCritical);
            return;
        }
        ExportKeyToLaunchd([key dataUsingEncoding:NSUTF8StringEncoding]);
        ShowAlert(@"已安全保存", @"Key 已写入 macOS 钥匙串，并为当前登录会话启用。", NSAlertStyleInformational);
    } else if (exists && response == NSAlertSecondButtonReturn) {
        RemoveDeepSeekKey();
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:@"/bin/launchctl"];
        task.arguments = @[@"unsetenv", @"DEEPSEEK_API_KEY"];
        [task launchAndReturnError:NULL];
        ShowAlert(@"已删除", @"DeepSeek API Key 已从钥匙串和当前会话移除。", NSAlertStyleInformational);
    }
}

- (void)quitSwitcher:(id)sender {
    (void)sender;
    [NSApp terminate:nil];
}

- (void)requestSwitch:(ProviderMode)mode {
    [NSApp activateIgnoringOtherApps:YES];

    if (mode == self.selectedMode) {
        ShowAlert(
            [NSString stringWithFormat:@"已经在使用 %@", ModeShortLabel(mode)],
            [NSString stringWithFormat:@"当前 Provider 是 %@。", ModeDisplayName(mode)],
            NSAlertStyleInformational
        );
        return;
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithFormat:
        @"切换到 %@？", ModeDisplayName(mode)];
    alert.informativeText =
        @"切换会退出并重新打开 Codex。正在运行的任务可能会中断，请先保存或等待任务完成。";
    [alert addButtonWithTitle:@"切换并重启"];
    [alert addButtonWithTitle:@"取消"];

    if ([alert runModal] != NSAlertFirstButtonReturn) {
        return;
    }

    NSError *error = nil;
    if (!RunSwitch(mode, &error)) {
        ShowAlert(@"切换失败", error.localizedDescription, NSAlertStyleCritical);
        [self refreshMenu];
        return;
    }

    self.selectedMode = mode;
    [self refreshMenu];
    [self restartCodex];
}

- (void)restartCodex {
    NSString *bundleID = @"com.openai.codex";
    for (NSRunningApplication *app in
         [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
        [app terminate];
    }
    [self waitForCodexExitAndOpen:12];
}

- (void)waitForCodexExitAndOpen:(NSInteger)attempts {
    NSString *bundleID = @"com.openai.codex";
    BOOL stillRunning =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID].count > 0;

    if (stillRunning && attempts > 0) {
        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
            dispatch_get_main_queue(),
            ^{
                [self waitForCodexExitAndOpen:attempts - 1];
            }
        );
        return;
    }

    if (stillRunning) {
        ShowAlert(
            @"配置已切换",
            @"Codex 没有在等待时间内退出，请手动完全退出并重新打开。",
            NSAlertStyleWarning
        );
        return;
    }

    NSURL *appURL = [NSURL fileURLWithPath:@"/Applications/ChatGPT.app"];
    NSWorkspaceOpenConfiguration *configuration =
        [NSWorkspaceOpenConfiguration configuration];
    configuration.activates = YES;
    [NSWorkspace.sharedWorkspace
        openApplicationAtURL:appURL
        configuration:configuration
        completionHandler:^(NSRunningApplication *application, NSError *error) {
            (void)application;
            if (error != nil) {
                ShowAlert(
                    @"配置已切换",
                    [NSString stringWithFormat:
                        @"无法自动打开 Codex：%@。请手动打开。",
                        error.localizedDescription],
                    NSAlertStyleWarning
                );
            }
        }];
}

@end

static int RunSelfTest(void) {
    NSString *script = [NSBundle.mainBundle pathForResource:@"codex-provider-switch"
                                                     ofType:nil];
    if (script == nil) {
        fprintf(stderr, "self_test=failed: switch resource missing\n");
        return 1;
    }

    NSError *error = nil;
    ProviderMode mode = CurrentProvider(&error);
    if (error != nil) {
        fprintf(stderr, "self_test=failed: config unavailable\n");
        return 1;
    }

    printf("self_test=ok\n");
    printf("current_provider=%s\n", ModeSlug(mode).UTF8String);
    printf("switch_resource=ok\n");
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--self-test") == 0) {
                return RunSelfTest();
            }
        }

        NSApplication *app = NSApplication.sharedApplication;
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
