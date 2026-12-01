#import "PanelViewController.h"
#import "TLLaunchctlRunner.h"
#import "TLDaemonProbe.h"
#import "TLPanelConfig.h"
#import "TLLogReader.h"

@interface PanelViewController ()

// 状态区
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *statusDetailLabel;
@property (nonatomic, strong) UILabel *infoLabel;      // fps/bitrate/port/capture 摘要
// 命令输出
@property (nonatomic, strong) UITextView *outputView;
// 配置输入
@property (nonatomic, strong) UITextField *fpsField;
@property (nonatomic, strong) UITextField *bitrateField;
@property (nonatomic, strong) UITextField *portField;
@property (nonatomic, strong) UITextField *keyframeField;
@property (nonatomic, strong) UITextField *captureField;
// 日志
@property (nonatomic, strong) UITextView *logView;
// 交互状态
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

@end

@implementation PanelViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.title = @"TrollLink 控制面板";
    [self buildUI];
    [self loadConfigIntoFields];
    [self refreshStatus];
    [self refreshLog];
}

#pragma mark - UI 构建

- (UITextField *)makeField:(NSString *)placeholder {
    UITextField *f = [[UITextField alloc] init];
    f.borderStyle = UITextBorderStyleRoundedRect;
    f.placeholder = placeholder;
    f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.font = [UIFont systemFontOfSize:14];
    return f;
}

- (UIButton *)makeButton:(NSString *)title color:(UIColor *)color action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.backgroundColor = color;
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.layer.cornerRadius = 8;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UILabel *)sectionTitle:(NSString *)text {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = [UIFont boldSystemFontOfSize:16];
    l.textColor = [UIColor labelColor];
    return l;
}

- (void)buildUI {
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-12],
    ]];

    UIStackView *root = [[UIStackView alloc] init];
    root.axis = UILayoutConstraintAxisVertical;
    root.spacing = 12;
    root.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:root];
    [NSLayoutConstraint activateConstraints:@[
        [root.topAnchor constraintEqualToAnchor:scroll.topAnchor],
        [root.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [root.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [root.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [root.widthAnchor constraintEqualToAnchor:scroll.widthAnchor],
    ]];

    // ---- 状态区 ----
    [root addArrangedSubview:[self sectionTitle:@"① 运行状态"]];
    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.font = [UIFont boldSystemFontOfSize:20];
    self.statusLabel.text = @"检测中…";
    self.statusLabel.textColor = [UIColor systemOrangeColor];
    [root addArrangedSubview:self.statusLabel];

    self.statusDetailLabel = [self makeSecondaryLabel];
    [root addArrangedSubview:self.statusDetailLabel];

    self.infoLabel = [self makeSecondaryLabel];
    [root addArrangedSubview:self.infoLabel];

    UIButton *refreshBtn = [self makeButton:@"刷新状态" color:[UIColor systemBlueColor] action:@selector(refreshStatus)];
    [root addArrangedSubview:refreshBtn];

    // ---- 控制按钮 ----
    [root addArrangedSubview:[self sectionTitle:@"② 进程控制"]];
    UIStackView *btnRow = [[UIStackView alloc] init];
    btnRow.axis = UILayoutConstraintAxisHorizontal;
    btnRow.distribution = UIStackViewDistributionFillEqually;
    btnRow.spacing = 8;
    [btnRow addArrangedSubview:[self makeButton:@"启动" color:[UIColor systemGreenColor] action:@selector(startDaemon)]];
    [btnRow addArrangedSubview:[self makeButton:@"停止" color:[UIColor systemRedColor] action:@selector(stopDaemon)]];
    [btnRow addArrangedSubview:[self makeButton:@"重启" color:[UIColor systemIndigoColor] action:@selector(restartDaemon)]];
    [root addArrangedSubview:btnRow];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    [root addArrangedSubview:self.spinner];

    // ---- 命令输出 ----
    [root addArrangedSubview:[self sectionTitle:@"③ 命令输出（含错误）"]];
    self.outputView = [self makeTextView];
    self.outputView.text = @"(尚无命令输出)";
    self.outputView.textColor = [UIColor secondaryLabelColor];
    [root addArrangedSubview:self.outputView];

    // ---- 配置区 ----
    [root addArrangedSubview:[self sectionTitle:@"④  daemon 配置"]];
    self.fpsField        = [self makeField:@"fps (默认 60)"];
    self.bitrateField    = [self makeField:@"码率 Mbps (默认 12)"];
    self.portField       = [self makeField:@"端口 (默认 5902)"];
    self.keyframeField   = [self makeField:@"关键帧间隔秒 (默认 1.0)"];
    self.captureField    = [self makeField:@"采集后端 framebuffer/replaykit"];
    self.captureField.keyboardType = UIKeyboardTypeDefault;
    for (UITextField *f in @[self.fpsField, self.bitrateField, self.portField, self.keyframeField, self.captureField]) {
        f.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        [root addArrangedSubview:f];
    }
    UIStackView *cfgBtns = [[UIStackView alloc] init];
    cfgBtns.axis = UILayoutConstraintAxisHorizontal;
    cfgBtns.distribution = UIStackViewDistributionFillEqually;
    cfgBtns.spacing = 8;
    [cfgBtns addArrangedSubview:[self makeButton:@"保存并应用" color:[UIColor systemBlueColor] action:@selector(applyConfig)]];
    [cfgBtns addArrangedSubview:[self makeButton:@"恢复默认" color:[UIColor systemGrayColor] action:@selector(resetConfig)]];
    [root addArrangedSubview:cfgBtns];

    // ---- 日志区 ----
    [root addArrangedSubview:[self sectionTitle:@"⑤  daemon 日志（最近 200 行）"]];
    UIButton *logRefresh = [self makeButton:@"刷新日志" color:[UIColor systemBlueColor] action:@selector(refreshLog)];
    [root addArrangedSubview:logRefresh];
    self.logView = [self makeTextView];
    self.logView.text = @"(加载中…)";
    [root addArrangedSubview:self.logView];

    // 日志框固定高度（否则会被内容撑得过长）
    [NSLayoutConstraint activateConstraints:@[
        [self.logView.heightAnchor constraintEqualToConstant:260],
        [self.outputView.heightAnchor constraintEqualToConstant:120],
    ]];
}

- (UILabel *)makeSecondaryLabel {
    UILabel *l = [[UILabel alloc] init];
    l.font = [UIFont systemFontOfSize:13];
    l.textColor = [UIColor secondaryLabelColor];
    l.numberOfLines = 0;
    return l;
}

- (UITextView *)makeTextView {
    UITextView *tv = [[UITextView alloc] init];
    tv.font = [UIFont fontWithName:@"Menlo" size:11] ?: [UIFont systemFontOfSize:11];
    tv.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    tv.textColor = [UIColor labelColor];
    tv.editable = NO;
    tv.scrollEnabled = YES;
    tv.layer.cornerRadius = 8;
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    return tv;
}

#pragma mark - 配置字段

- (void)loadConfigIntoFields {
    TLPanelConfig *cfg = [TLPanelConfig load];
    self.fpsField.text        = @(cfg.fps).stringValue;
    self.bitrateField.text    = @(cfg.bitrateMbps).stringValue;
    self.portField.text       = @(cfg.port).stringValue;
    self.keyframeField.text   = [NSString stringWithFormat:@"%.2f", cfg.keyframeInterval];
    self.captureField.text    = cfg.capture;
    [self updateInfoLabelFromConfig:cfg];
}

- (void)updateInfoLabelFromConfig:(TLPanelConfig *)cfg {
    self.infoLabel.text = [NSString stringWithFormat:
        @"配置: %ld fps · %ld Mbps · 端口 %ld · %@ · IDR %.2fs",
        (long)cfg.fps, (long)cfg.bitrateMbps, (long)cfg.port, cfg.capture, cfg.keyframeInterval];
}

- (TLPanelConfig *)configFromFieldsWithError:(NSString **)errMsg {
    TLPanelConfig *cfg = [TLPanelConfig load];
    NSInteger fps = self.fpsField.text.integerValue;
    NSInteger br  = self.bitrateField.text.integerValue;
    NSInteger port = self.portField.text.integerValue;
    double kf = self.keyframeField.text.doubleValue;
    NSString *cap = [self.captureField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (fps < 1 || fps > 240) { *errMsg = @"fps 需在 1~240 之间"; return nil; }
    if (br < 1 || br > 500)   { *errMsg = @"码率需在 1~500 Mbps 之间"; return nil; }
    if (port < 1 || port > 65535) { *errMsg = @"端口需在 1~65535 之间"; return nil; }
    if (kf <= 0 || kf > 60)   { *errMsg = @"关键帧间隔需在 0~60 秒之间"; return nil; }
    if (![cap isEqualToString:@"framebuffer"] && ![cap isEqualToString:@"replaykit"]) {
        *errMsg = @"采集后端只能是 framebuffer 或 replaykit"; return nil;
    }
    cfg.fps = fps; cfg.bitrateMbps = br; cfg.port = port; cfg.keyframeInterval = kf; cfg.capture = cap;
    return cfg;
}

#pragma mark - 状态刷新

- (void)refreshStatus {
    TLPanelConfig *cfg = [TLPanelConfig load];
    [TLDaemonProbe probePort:cfg.port completion:^(BOOL listening, NSString *detail) {
        self.statusLabel.text = listening ? @"● 运行中（端口可连接）" : @"● 未运行（端口未监听）";
        self.statusLabel.textColor = listening ? [UIColor systemGreenColor] : [UIColor systemRedColor];
        self.statusDetailLabel.text = detail;
        [self updateInfoLabelFromConfig:cfg];
    }];
}

- (void)refreshLog {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *text = [TLLogReader readLastLines:200];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.logView.text = text;
            [self.logView scrollRangeToVisible:NSMakeRange(self.logView.text.length, 0)];
        });
    });
}

#pragma mark - 命令动作

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    if (busy) [self.spinner startAnimating]; else [self.spinner stopAnimating];
    for (UIView *v in self.view.subviews) v.userInteractionEnabled = !busy;
    // 上面只遍历直接子 view，ScrollView 内控件仍需禁用；用 view 层 alpha 提示即可
    self.view.alpha = busy ? 0.85 : 1.0;
}

- (void)appendOutput:(NSString *)text {
    self.outputView.textColor = [UIColor labelColor];
    self.outputView.text = text;
    [self.outputView scrollRangeToVisible:NSMakeRange(self.outputView.text.length, 0)];
}

- (void)startDaemon {
    if (self.busy) return;
    self.busy = YES;
    [self appendOutput:@"执行: launchctl bootstrap ...\n(请稍候)"];
    // 先清掉旧的（可能已死），再 bootstrap；两步输出都展示
    [TLLaunchctlRunner bootout:^(TLCommandResult *out) {
        NSString *first = [NSString stringWithFormat:@"$ launchctl bootout system <plist>\n%@\n(exit=%d)\n\n",
                           out.output, out.exitCode];
        [TLLaunchctlRunner bootstrap:^(TLCommandResult *res) {
            NSString *all = [NSString stringWithFormat:@"%@$ launchctl bootstrap system <plist>\n%@\n(exit=%d)\n%@",
                             first, res.output, res.exitCode,
                             res.succeeded ? @"\n[成功] 服务已注册并启动。" : @"\n[失败] 请查看上方 launchctl 原始错误。"];
            [self appendOutput:all];
            self.busy = NO;
            [self refreshStatus];
            [self refreshLog];
        }];
    }];
}

- (void)stopDaemon {
    if (self.busy) return;
    self.busy = YES;
    [self appendOutput:@"执行: launchctl bootout ..."];
    [TLLaunchctlRunner bootout:^(TLCommandResult *res) {
        NSString *all = [NSString stringWithFormat:@"$ launchctl bootout system <plist>\n%@\n(exit=%d)\n%@",
                         res.output, res.exitCode,
                         res.succeeded ? @"\n[成功] 服务已卸载。" : @"\n[提示] bootout 失败（服务可能本就未注册），见上方原始错误。"];
        [self appendOutput:all];
        self.busy = NO;
        [self refreshStatus];
    }];
}

- (void)restartDaemon {
    if (self.busy) return;
    self.busy = YES;
    [self appendOutput:@"执行: launchctl kickstart -k ..."];
    [TLLaunchctlRunner kickstart:^(TLCommandResult *res) {
        NSString *all = [NSString stringWithFormat:@"$ launchctl kickstart -k system/com.trolllink.videodaemon\n%@\n(exit=%d)\n%@",
                         res.output, res.exitCode,
                         res.succeeded ? @"\n[成功] 已强制重启。" : @"\n[失败] 请查看上方 launchctl 原始错误。"];
        [self appendOutput:all];
        self.busy = NO;
        [self refreshStatus];
        [self refreshLog];
    }];
}

- (void)applyConfig {
    if (self.busy) return;
    NSString *err = nil;
    TLPanelConfig *cfg = [self configFromFieldsWithError:&err];
    if (!cfg) { [self appendOutput:[NSString stringWithFormat:@"[输入错误] %@", err]]; return; }

    self.busy = YES;
    NSError *applyErr = nil;
    BOOL ok = [cfg applyToDaemonWithError:&applyErr];
    if (!ok) {
        [self appendOutput:[NSString stringWithFormat:@"[失败] 写配置失败: %@",
                            applyErr.localizedDescription ?: @"未知错误"]];
        self.busy = NO;
        return;
    }
    // 配置已写入 launchd plist，需 kickstart 让新参数生效
    [self appendOutput:@"配置已写入；正在 kickstart 使新参数生效…"];
    [TLLaunchctlRunner kickstart:^(TLCommandResult *res) {
        NSString *all = [NSString stringWithFormat:
            @"配置已写入:\n  /var/jb/var/preferences/com.trolllink.panel.plist\n  /var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist (ProgramArguments)\n\n$ kickstart -k\n%@\n(exit=%d)\n%@",
            res.output, res.exitCode,
            res.succeeded ? @"\n[成功] 新配置已生效。" : @"\n[注意] 配置已保存，但 kickstart 失败，下次启动生效。"];
        [self appendOutput:all];
        self.busy = NO;
        [self updateInfoLabelFromConfig:cfg];
        [self refreshStatus];
        [self refreshLog];
    }];
}

- (void)resetConfig {
    TLPanelConfig *cfg = [TLPanelConfig load];
    [cfg resetDefaults];
    [cfg save];
    [self loadConfigIntoFields];
    [self appendOutput:@"已恢复默认值（尚未应用到 daemon；点“保存并应用”生效）。"];
}

@end
