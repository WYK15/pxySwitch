#import "PXYRootViewController.h"
#import "PXYNetworkDetailViewController.h"
#import "PXYProxyConfig.h"
#import "PXYProxyManager.h"
#import "PXYProxyScanner.h"
#import "PXYUtil.h"

typedef NS_ENUM(NSInteger, PXYSection) {
    PXYSectionStatus = 0,
    PXYSectionManualConfig,
    PXYSectionLANScanner,
    PXYSectionSavedProxies,
    PXYSectionCount
};

@interface PXYRootViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) PXYProxyScanner *scanner;

// Live system state
@property (nonatomic, copy, nullable) NSString *currentSSID;
@property (nonatomic, strong, nullable) PXYProxyConfig *activeProxy;
@property (nonatomic, assign) BOOL isApplyingProxy;

// Manual form state
@property (nonatomic, copy) NSString *inputHost;
@property (nonatomic, copy) NSString *inputPort;
@property (nonatomic, assign) BOOL inputAuthEnabled;
@property (nonatomic, copy) NSString *inputUsername;
@property (nonatomic, copy) NSString *inputPassword;

// Reusable text fields kept strongly so values don't get lost during scrolling
@property (nonatomic, strong) UITextField *hostField;
@property (nonatomic, strong) UITextField *portField;
@property (nonatomic, strong) UITextField *usernameField;
@property (nonatomic, strong) UITextField *passwordField;
@property (nonatomic, strong) UITextField *scanPortField;

// Scan state
@property (nonatomic, strong) NSMutableArray<PXYProxyConfig *> *scannedProxies;
@property (nonatomic, assign) float scanProgress;
@property (nonatomic, assign) BOOL hasScannedOnce;

@end

@implementation PXYRootViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"pxySwitch";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationController.navigationBar.prefersLargeTitles = YES;

    self.scanner = [[PXYProxyScanner alloc] init];
    self.scannedProxies = [NSMutableArray array];

    self.inputHost = @"";
    self.inputPort = [NSString stringWithFormat:@"%ld", (long)[PXYProxyManager sharedManager].lastScanPort];
    self.inputAuthEnabled = NO;
    self.inputUsername = @"";
    self.inputPassword = @"";

    [self setupNavigationBar];
    [self setupInputFields];
    [self setupTableView];
    [self refreshLiveStatus];

    // Pre-fill form with currently active proxy or most recent saved proxy
    PXYProxyConfig *initial = self.activeProxy ?: [PXYProxyManager sharedManager].savedProxies.firstObject;
    if (initial) {
        [self loadConfigIntoForm:initial];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshLiveStatus)
                                                 name:UIApplicationWillEnterForegroundNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.scanner cancelScan];
}

#pragma mark - Setup

- (void)setupNavigationBar {
    UIBarButtonItem *networkItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"network"]
                                                                    style:UIBarButtonItemStylePlain
                                                                   target:self
                                                                   action:@selector(openNetworkDetail)];
    UIBarButtonItem *refreshItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
                                                                    style:UIBarButtonItemStylePlain
                                                                   target:self
                                                                   action:@selector(refreshLiveStatus)];
    self.navigationItem.rightBarButtonItems = @[networkItem, refreshItem];
}

- (UIToolbar *)keyboardDoneToolbar {
    UIToolbar *toolbar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
                                                                          target:nil
                                                                          action:nil];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"完成"
                                                             style:UIBarButtonItemStyleDone
                                                            target:self
                                                            action:@selector(dismissKeyboard)];
    toolbar.items = @[flex, done];
    [toolbar sizeToFit];
    return toolbar;
}

- (UITextField *)createFormTextFieldWithPlaceholder:(NSString *)placeholder
                                       keyboardType:(UIKeyboardType)keyboardType
                                             secure:(BOOL)secure {
    UITextField *tf = [[UITextField alloc] init];
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    tf.placeholder = placeholder;
    tf.keyboardType = keyboardType;
    tf.secureTextEntry = secure;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.textAlignment = NSTextAlignmentRight;
    tf.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
    tf.delegate = self;
    tf.returnKeyType = UIReturnKeyDone;
    if (keyboardType == UIKeyboardTypeNumberPad) {
        tf.inputAccessoryView = [self keyboardDoneToolbar];
    }
    [tf addTarget:self action:@selector(textFieldDidChange:) forControlEvents:UIControlEventEditingChanged];
    return tf;
}

- (void)setupInputFields {
    self.hostField = [self createFormTextFieldWithPlaceholder:@"域名或 IP (如 192.168.1.10)"
                                                 keyboardType:UIKeyboardTypeURL
                                                       secure:NO];
    self.portField = [self createFormTextFieldWithPlaceholder:@"1 - 65535"
                                                 keyboardType:UIKeyboardTypeNumberPad
                                                       secure:NO];
    self.portField.text = self.inputPort;

    self.usernameField = [self createFormTextFieldWithPlaceholder:@"选填"
                                                     keyboardType:UIKeyboardTypeASCIICapable
                                                           secure:NO];
    self.passwordField = [self createFormTextFieldWithPlaceholder:@"选填"
                                                     keyboardType:UIKeyboardTypeASCIICapable
                                                           secure:YES];

    self.scanPortField = [[UITextField alloc] init];
    self.scanPortField.translatesAutoresizingMaskIntoConstraints = NO;
    self.scanPortField.placeholder = @"8888";
    self.scanPortField.text = [NSString stringWithFormat:@"%ld", (long)[PXYProxyManager sharedManager].lastScanPort];
    self.scanPortField.keyboardType = UIKeyboardTypeNumberPad;
    self.scanPortField.borderStyle = UITextBorderStyleRoundedRect;
    self.scanPortField.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
    self.scanPortField.textAlignment = NSTextAlignmentCenter;
    self.scanPortField.inputAccessoryView = [self keyboardDoneToolbar];
    self.scanPortField.delegate = self;
}

- (void)setupTableView {
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52;

    UIRefreshControl *refreshControl = [[UIRefreshControl alloc] init];
    [refreshControl addTarget:self action:@selector(handlePullToRefresh:) forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = refreshControl;

    [self.view addSubview:self.tableView];
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
}

#pragma mark - State & Actions

- (void)dismissKeyboard {
    [self.view endEditing:YES];
}

- (void)handlePullToRefresh:(UIRefreshControl *)sender {
    [self refreshLiveStatus];
    [sender endRefreshing];
}

- (void)refreshLiveStatus {
    PXYProxyManager *manager = [PXYProxyManager sharedManager];
    self.currentSSID = [manager currentWiFiSSID];
    self.activeProxy = [manager currentSystemProxy];
    [self.tableView reloadData];
}

- (void)loadConfigIntoForm:(PXYProxyConfig *)config {
    if (!config) return;
    self.inputHost = config.host ?: @"";
    self.inputPort = [NSString stringWithFormat:@"%ld", (long)config.port];
    self.inputAuthEnabled = config.authEnabled;
    self.inputUsername = config.username ?: @"";
    self.inputPassword = config.password ?: @"";

    self.hostField.text = self.inputHost;
    self.portField.text = self.inputPort;
    self.usernameField.text = self.inputUsername;
    self.passwordField.text = self.inputPassword;
}

- (void)openNetworkDetail {
    PXYNetworkDetailViewController *vc = [[PXYNetworkDetailViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)textFieldDidChange:(UITextField *)textField {
    if (textField == self.hostField) {
        self.inputHost = textField.text ?: @"";
    } else if (textField == self.portField) {
        self.inputPort = textField.text ?: @"";
    } else if (textField == self.usernameField) {
        self.inputUsername = textField.text ?: @"";
    } else if (textField == self.passwordField) {
        self.inputPassword = textField.text ?: @"";
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)authSwitchChanged:(UISwitch *)sender {
    [self dismissKeyboard];
    self.inputAuthEnabled = sender.isOn;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionManualConfig]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)applyManualProxyTapped {
    [self dismissKeyboard];
    if (self.isApplyingProxy) return;

    NSString *hostError = nil;
    if (!PXYIsValidHost(self.inputHost, &hostError)) {
        PXYNotifyHaptic(UINotificationFeedbackTypeWarning);
        PXYShowToast(self.view, hostError ?: @"服务器地址无效", YES);
        return;
    }

    NSInteger port = [self.inputPort integerValue];
    if (!PXYIsValidPort(port)) {
        PXYNotifyHaptic(UINotificationFeedbackTypeWarning);
        PXYShowToast(self.view, @"请输入有效端口 (1 - 65535)", YES);
        return;
    }

    if (self.inputAuthEnabled && (self.inputUsername.length == 0 || self.inputPassword.length == 0)) {
        PXYNotifyHaptic(UINotificationFeedbackTypeWarning);
        PXYShowToast(self.view, @"开启认证后请填写用户名和密码", YES);
        return;
    }

    PXYProxyConfig *config = [[PXYProxyConfig alloc] initWithHost:self.inputHost
                                                             port:port
                                                      authEnabled:self.inputAuthEnabled
                                                         username:self.inputAuthEnabled ? self.inputUsername : nil
                                                         password:self.inputAuthEnabled ? self.inputPassword : nil];
    [self applyProxyConfig:config];
}

- (void)applyProxyConfig:(PXYProxyConfig *)config {
    if (self.isApplyingProxy) return;
    self.isApplyingProxy = YES;
    [self loadConfigIntoForm:config];
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    [[PXYProxyManager sharedManager] applyProxy:config completion:^(BOOL success, NSString * _Nullable message) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.isApplyingProxy = NO;
        [self refreshLiveStatus];
        PXYNotifyHaptic(success ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeError);
        PXYShowToast(self.view, message ?: (success ? @"设置成功" : @"设置失败"), !success);
    }];
}

- (void)clearProxyTapped {
    [self dismissKeyboard];
    if (self.isApplyingProxy) return;

    self.isApplyingProxy = YES;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionStatus]
                  withRowAnimation:UITableViewRowAnimationNone];

    __weak typeof(self) weakSelf = self;
    [[PXYProxyManager sharedManager] clearProxyWithCompletion:^(BOOL success, NSString * _Nullable message) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.isApplyingProxy = NO;
        [self refreshLiveStatus];
        PXYNotifyHaptic(success ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeError);
        PXYShowToast(self.view, message ?: (success ? @"已清除代理" : @"清除失败"), !success);
    }];
}

- (void)scanButtonTapped {
    [self dismissKeyboard];
    if (self.scanner.isScanning) {
        [self.scanner cancelScan];
        self.scanProgress = 0;
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionLANScanner]
                      withRowAnimation:UITableViewRowAnimationNone];
        return;
    }

    NSInteger port = [self.scanPortField.text integerValue];
    if (!PXYIsValidPort(port)) {
        PXYNotifyHaptic(UINotificationFeedbackTypeWarning);
        PXYShowToast(self.view, @"请输入有效扫描端口 (1 - 65535)", YES);
        return;
    }

    [PXYProxyManager sharedManager].lastScanPort = port;
    [self.scannedProxies removeAllObjects];
    self.scanProgress = 0.02f;
    self.hasScannedOnce = YES;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionLANScanner]
                  withRowAnimation:UITableViewRowAnimationAutomatic];

    __weak typeof(self) weakSelf = self;
    [self.scanner startScanOnPort:port progress:^(float progress) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.scanProgress = progress;
        NSIndexPath *ctrlPath = [NSIndexPath indexPathForRow:0 inSection:PXYSectionLANScanner];
        UITableViewCell *ctrlCell = [self.tableView cellForRowAtIndexPath:ctrlPath];
        UIProgressView *bar = [ctrlCell.contentView viewWithTag:1001];
        if ([bar isKindOfClass:[UIProgressView class]]) {
            [bar setProgress:progress animated:YES];
        }
    } foundHost:^(PXYProxyConfig *config) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.scannedProxies addObject:config];
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionLANScanner]
                      withRowAnimation:UITableViewRowAnimationAutomatic];
    } completion:^(NSArray<PXYProxyConfig *> *results, NSString * _Nullable errorMessage) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        self.scanProgress = 0;
        [self.scannedProxies setArray:results];
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionLANScanner]
                      withRowAnimation:UITableViewRowAnimationAutomatic];
        if (errorMessage) {
            PXYNotifyHaptic(UINotificationFeedbackTypeError);
            PXYShowToast(self.view, errorMessage, YES);
        } else if (results.count == 0) {
            PXYShowToast(self.view, [NSString stringWithFormat:@"未在端口 %ld 发现可用代理", (long)port], NO);
        } else {
            PXYNotifyHaptic(UINotificationFeedbackTypeSuccess);
            PXYShowToast(self.view, [NSString stringWithFormat:@"发现 %lu 个代理服务", (unsigned long)results.count], NO);
        }
    }];
}

- (void)quickPortChipTapped:(UIButton *)sender {
    NSInteger port = sender.tag;
    self.scanPortField.text = [NSString stringWithFormat:@"%ld", (long)port];
    [PXYProxyManager sharedManager].lastScanPort = port;
    PXYImpactHaptic(UIImpactFeedbackStyleLight);
    if (!self.scanner.isScanning) {
        [self scanButtonTapped];
    }
}

- (void)quickApplyFromScannedButtonTapped:(UIButton *)sender {
    NSInteger idx = sender.tag;
    if (idx >= 0 && idx < (NSInteger)self.scannedProxies.count) {
        PXYImpactHaptic(UIImpactFeedbackStyleMedium);
        [self applyProxyConfig:self.scannedProxies[idx]];
    }
}

- (void)quickApplyFromSavedButtonTapped:(UIButton *)sender {
    NSArray<PXYProxyConfig *> *saved = [PXYProxyManager sharedManager].savedProxies;
    NSInteger idx = sender.tag;
    if (idx >= 0 && idx < (NSInteger)saved.count) {
        PXYImpactHaptic(UIImpactFeedbackStyleMedium);
        [self applyProxyConfig:saved[idx]];
    }
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [PXYProxyManager sharedManager].savedProxies.count > 0 ? PXYSectionCount : (PXYSectionCount - 1);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ((PXYSection)section) {
        case PXYSectionStatus:
            return 1;
        case PXYSectionManualConfig:
            // Host, Port, AuthSwitch, [Username, Password], ApplyButton
            return self.inputAuthEnabled ? 6 : 4;
        case PXYSectionLANScanner:
            // Scan control row + quick port chips + (results or empty hint)
            return 2 + (self.scannedProxies.count > 0 ? self.scannedProxies.count : (self.hasScannedOnce && !self.scanner.isScanning ? 1 : 0));
        case PXYSectionSavedProxies:
            return [PXYProxyManager sharedManager].savedProxies.count;
        default:
            return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch ((PXYSection)section) {
        case PXYSectionStatus:
            return @"当前状态";
        case PXYSectionManualConfig:
            return @"手动配置（支持域名或 IP）";
        case PXYSectionLANScanner:
            return @"局域网代理扫描";
        case PXYSectionSavedProxies:
            return @"最近使用";
        default:
            return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == PXYSectionSavedProxies) {
        return @"点击条目载入编辑，点击右侧「启用」一键切换，左滑删除";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    switch ((PXYSection)indexPath.section) {
        case PXYSectionStatus:
            return [self statusCell];
        case PXYSectionManualConfig:
            return [self manualConfigCellForRow:indexPath.row];
        case PXYSectionLANScanner:
            return [self scannerCellForRow:indexPath.row];
        case PXYSectionSavedProxies:
            return [self savedProxyCellForRow:indexPath.row];
        default:
            return [[UITableViewCell alloc] init];
    }
}

#pragma mark - Cell Builders

- (UITableViewCell *)statusCell {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    BOOL hasWiFi = self.currentSSID.length > 0;
    BOOL hasProxy = self.activeProxy != nil;

    UIImageView *wifiIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:hasWiFi ? @"wifi" : @"wifi.slash"]];
    wifiIcon.translatesAutoresizingMaskIntoConstraints = NO;
    wifiIcon.tintColor = hasWiFi ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
    wifiIcon.contentMode = UIViewContentModeScaleAspectFit;

    UILabel *ssidLabel = [[UILabel alloc] init];
    ssidLabel.translatesAutoresizingMaskIntoConstraints = NO;
    ssidLabel.text = hasWiFi ? self.currentSSID : @"未连接 Wi-Fi";
    ssidLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    ssidLabel.textColor = [UIColor labelColor];

    // Status pill
    UIView *badge = [[UIView alloc] init];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.layer.cornerRadius = 9;
    badge.backgroundColor = hasProxy
        ? [[UIColor systemGreenColor] colorWithAlphaComponent:0.16]
        : [[UIColor secondaryLabelColor] colorWithAlphaComponent:0.12];

    UILabel *badgeLabel = [[UILabel alloc] init];
    badgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    badgeLabel.text = hasProxy ? @"代理已开启" : @"未开启代理";
    badgeLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    badgeLabel.textColor = hasProxy ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
    [badge addSubview:badgeLabel];

    UILabel *proxyDetailLabel = [[UILabel alloc] init];
    proxyDetailLabel.translatesAutoresizingMaskIntoConstraints = NO;
    if (hasProxy) {
        NSString *authTag = self.activeProxy.authEnabled ? @"  🔒" : @"";
        proxyDetailLabel.text = [NSString stringWithFormat:@"%@%@", self.activeProxy.endpointString, authTag];
        proxyDetailLabel.textColor = [UIColor labelColor];
    } else {
        proxyDetailLabel.text = @"当前 Wi-Fi 直连，未配置 HTTP/HTTPS 代理";
        proxyDetailLabel.textColor = [UIColor secondaryLabelColor];
    }
    proxyDetailLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightRegular];
    proxyDetailLabel.numberOfLines = 1;
    proxyDetailLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;

    UIButton *clearBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    clearBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [clearBtn setTitle:@"清除" forState:UIControlStateNormal];
    clearBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    clearBtn.layer.cornerRadius = 14;
    clearBtn.contentEdgeInsets = UIEdgeInsetsMake(6, 12, 6, 12);
    if (hasProxy && !self.isApplyingProxy) {
        clearBtn.enabled = YES;
        [clearBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        clearBtn.backgroundColor = [[UIColor systemRedColor] colorWithAlphaComponent:0.12];
    } else {
        clearBtn.enabled = NO;
        [clearBtn setTitleColor:[UIColor tertiaryLabelColor] forState:UIControlStateNormal];
        clearBtn.backgroundColor = [[UIColor secondaryLabelColor] colorWithAlphaComponent:0.08];
    }
    [clearBtn addTarget:self action:@selector(clearProxyTapped) forControlEvents:UIControlEventTouchUpInside];

    [cell.contentView addSubview:wifiIcon];
    [cell.contentView addSubview:ssidLabel];
    [cell.contentView addSubview:badge];
    [cell.contentView addSubview:proxyDetailLabel];
    [cell.contentView addSubview:clearBtn];

    [NSLayoutConstraint activateConstraints:@[
        [wifiIcon.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [wifiIcon.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:14],
        [wifiIcon.widthAnchor constraintEqualToConstant:20],
        [wifiIcon.heightAnchor constraintEqualToConstant:20],

        [ssidLabel.leadingAnchor constraintEqualToAnchor:wifiIcon.trailingAnchor constant:8],
        [ssidLabel.centerYAnchor constraintEqualToAnchor:wifiIcon.centerYAnchor],

        [badge.leadingAnchor constraintEqualToAnchor:ssidLabel.trailingAnchor constant:8],
        [badge.centerYAnchor constraintEqualToAnchor:ssidLabel.centerYAnchor],
        [badge.trailingAnchor constraintLessThanOrEqualToAnchor:clearBtn.leadingAnchor constant:-8],

        [badgeLabel.topAnchor constraintEqualToAnchor:badge.topAnchor constant:3],
        [badgeLabel.bottomAnchor constraintEqualToAnchor:badge.bottomAnchor constant:-3],
        [badgeLabel.leadingAnchor constraintEqualToAnchor:badge.leadingAnchor constant:7],
        [badgeLabel.trailingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:-7],

        [clearBtn.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
        [clearBtn.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        [clearBtn.widthAnchor constraintGreaterThanOrEqualToConstant:56],

        [proxyDetailLabel.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [proxyDetailLabel.trailingAnchor constraintLessThanOrEqualToAnchor:clearBtn.leadingAnchor constant:-10],
        [proxyDetailLabel.topAnchor constraintEqualToAnchor:wifiIcon.bottomAnchor constant:8],
        [proxyDetailLabel.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-14]
    ]];

    [ssidLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [badge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [clearBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    return cell;
}

- (UITableViewCell *)formFieldCellWithTitle:(NSString *)title textField:(UITextField *)textField {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
    titleLabel.textColor = [UIColor labelColor];

    [textField removeFromSuperview];
    [cell.contentView addSubview:titleLabel];
    [cell.contentView addSubview:textField];

    [titleLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [titleLabel.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        [titleLabel.widthAnchor constraintGreaterThanOrEqualToConstant:64],

        [textField.leadingAnchor constraintEqualToAnchor:titleLabel.trailingAnchor constant:12],
        [textField.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
        [textField.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:11],
        [textField.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-11],
        [textField.heightAnchor constraintGreaterThanOrEqualToConstant:26]
    ]];
    return cell;
}

- (UITableViewCell *)manualConfigCellForRow:(NSInteger)row {
    if (row == 0) {
        return [self formFieldCellWithTitle:@"服务器" textField:self.hostField];
    }
    if (row == 1) {
        return [self formFieldCellWithTitle:@"端口" textField:self.portField];
    }
    if (row == 2) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"身份认证";
        cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        UISwitch *authSwitch = [[UISwitch alloc] init];
        authSwitch.on = self.inputAuthEnabled;
        [authSwitch addTarget:self action:@selector(authSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = authSwitch;
        return cell;
    }
    if (self.inputAuthEnabled && row == 3) {
        return [self formFieldCellWithTitle:@"用户名" textField:self.usernameField];
    }
    if (self.inputAuthEnabled && row == 4) {
        return [self formFieldCellWithTitle:@"密码" textField:self.passwordField];
    }

    // Apply button row
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    UIButton *applyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    applyBtn.translatesAutoresizingMaskIntoConstraints = NO;
    applyBtn.backgroundColor = self.isApplyingProxy
        ? [[UIColor systemBlueColor] colorWithAlphaComponent:0.5]
        : [UIColor systemBlueColor];
    applyBtn.layer.cornerRadius = 10;
    applyBtn.enabled = !self.isApplyingProxy;
    [applyBtn setTitle:self.isApplyingProxy ? @"正在应用..." : @"应用代理" forState:UIControlStateNormal];
    [applyBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    applyBtn.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [applyBtn addTarget:self action:@selector(applyManualProxyTapped) forControlEvents:UIControlEventTouchUpInside];

    [cell.contentView addSubview:applyBtn];
    [NSLayoutConstraint activateConstraints:@[
        [applyBtn.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:10],
        [applyBtn.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10],
        [applyBtn.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [applyBtn.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
        [applyBtn.heightAnchor constraintEqualToConstant:44]
    ]];

    if (self.isApplyingProxy) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        spinner.translatesAutoresizingMaskIntoConstraints = NO;
        spinner.color = [UIColor whiteColor];
        [spinner startAnimating];
        [applyBtn addSubview:spinner];
        [NSLayoutConstraint activateConstraints:@[
            [spinner.trailingAnchor constraintEqualToAnchor:applyBtn.titleLabel.leadingAnchor constant:-8],
            [spinner.centerYAnchor constraintEqualToAnchor:applyBtn.centerYAnchor]
        ]];
    }
    return cell;
}

- (UITableViewCell *)scannerCellForRow:(NSInteger)row {
    if (row == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

        UILabel *label = [[UILabel alloc] init];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.text = @"目标端口";
        label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];

        [self.scanPortField removeFromSuperview];

        UIButton *scanBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        scanBtn.translatesAutoresizingMaskIntoConstraints = NO;
        BOOL scanning = self.scanner.isScanning;
        [scanBtn setTitle:scanning ? @"停止" : @"扫描" forState:UIControlStateNormal];
        scanBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        scanBtn.layer.cornerRadius = 8;
        scanBtn.contentEdgeInsets = UIEdgeInsetsMake(7, 14, 7, 14);
        if (scanning) {
            [scanBtn setTitleColor:[UIColor systemOrangeColor] forState:UIControlStateNormal];
            scanBtn.backgroundColor = [[UIColor systemOrangeColor] colorWithAlphaComponent:0.14];
        } else {
            [scanBtn setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
            scanBtn.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.12];
        }
        [scanBtn addTarget:self action:@selector(scanButtonTapped) forControlEvents:UIControlEventTouchUpInside];

        UIProgressView *progressBar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        progressBar.translatesAutoresizingMaskIntoConstraints = NO;
        progressBar.tag = 1001;
        progressBar.hidden = !scanning;
        progressBar.progress = self.scanProgress;

        [cell.contentView addSubview:label];
        [cell.contentView addSubview:self.scanPortField];
        [cell.contentView addSubview:scanBtn];
        [cell.contentView addSubview:progressBar];

        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [label.centerYAnchor constraintEqualToAnchor:self.scanPortField.centerYAnchor],

            [self.scanPortField.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:12],
            [self.scanPortField.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:10],
            [self.scanPortField.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10],
            [self.scanPortField.widthAnchor constraintEqualToConstant:92],
            [self.scanPortField.heightAnchor constraintEqualToConstant:34],

            [scanBtn.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [scanBtn.centerYAnchor constraintEqualToAnchor:self.scanPortField.centerYAnchor],

            [progressBar.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
            [progressBar.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
            [progressBar.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
            [progressBar.heightAnchor constraintEqualToConstant:2]
        ]];
        return cell;
    }

    if (row == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

        UIStackView *stack = [[UIStackView alloc] init];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.spacing = 8;
        stack.distribution = UIStackViewDistributionFillEqually;

        NSArray<NSNumber *> *ports = @[@8888, @8080, @7890, @9090];
        for (NSNumber *portNum in ports) {
            UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
            chip.tag = portNum.integerValue;
            [chip setTitle:[NSString stringWithFormat:@":%@", portNum] forState:UIControlStateNormal];
            chip.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
            chip.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
            chip.layer.cornerRadius = 8;
            chip.layer.borderWidth = 1.0 / [UIScreen mainScreen].scale;
            chip.layer.borderColor = [UIColor separatorColor].CGColor;
            [chip addTarget:self action:@selector(quickPortChipTapped:) forControlEvents:UIControlEventTouchUpInside];
            [stack addArrangedSubview:chip];
        }

        [cell.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8],
            [stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
            [stack.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [stack.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [stack.heightAnchor constraintEqualToConstant:30]
        ]];
        return cell;
    }

    // Empty state
    if (self.scannedProxies.count == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"未发现开放该端口的局域网主机";
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        return cell;
    }

    NSInteger idx = row - 2;
    PXYProxyConfig *config = self.scannedProxies[idx];
    return [self proxyEntryCellForConfig:config
                                     tag:idx
                                  action:@selector(quickApplyFromScannedButtonTapped:)];
}

- (UITableViewCell *)savedProxyCellForRow:(NSInteger)row {
    NSArray<PXYProxyConfig *> *saved = [PXYProxyManager sharedManager].savedProxies;
    PXYProxyConfig *config = saved[row];
    return [self proxyEntryCellForConfig:config
                                     tag:row
                                  action:@selector(quickApplyFromSavedButtonTapped:)];
}

- (UITableViewCell *)proxyEntryCellForConfig:(PXYProxyConfig *)config tag:(NSInteger)tag action:(SEL)action {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];

    BOOL isCurrent = [config matchesEndpointOfConfig:self.activeProxy];
    UIImage *icon = [UIImage systemImageNamed:isCurrent ? @"checkmark.circle.fill" : @"server.rack"];
    cell.imageView.image = icon;
    cell.imageView.tintColor = isCurrent ? [UIColor systemGreenColor] : [UIColor systemBlueColor];

    cell.textLabel.text = config.endpointString;
    cell.textLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:isCurrent ? UIFontWeightSemibold : UIFontWeightRegular];

    if (config.authEnabled && config.username.length > 0) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"认证账号: %@", config.username];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    } else if (isCurrent) {
        cell.detailTextLabel.text = @"当前生效";
        cell.detailTextLabel.textColor = [UIColor systemGreenColor];
    } else {
        cell.detailTextLabel.text = nil;
    }

    UIButton *useBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    useBtn.tag = tag;
    [useBtn setTitle:isCurrent ? @"重设" : @"启用" forState:UIControlStateNormal];
    useBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    useBtn.layer.cornerRadius = 13;
    useBtn.contentEdgeInsets = UIEdgeInsetsMake(5, 12, 5, 12);
    useBtn.backgroundColor = isCurrent
        ? [[UIColor systemGreenColor] colorWithAlphaComponent:0.14]
        : [[UIColor systemBlueColor] colorWithAlphaComponent:0.12];
    [useBtn setTitleColor:isCurrent ? [UIColor systemGreenColor] : [UIColor systemBlueColor] forState:UIControlStateNormal];
    [useBtn sizeToFit];
    [useBtn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    cell.accessoryView = useBtn;

    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self dismissKeyboard];

    if (indexPath.section == PXYSectionLANScanner && indexPath.row >= 2 && self.scannedProxies.count > 0) {
        PXYProxyConfig *cfg = self.scannedProxies[indexPath.row - 2];
        [self loadConfigIntoForm:cfg];
        PXYImpactHaptic(UIImpactFeedbackStyleLight);
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionManualConfig]
                      withRowAnimation:UITableViewRowAnimationNone];
        PXYShowToast(self.view, [NSString stringWithFormat:@"已填入 %@，可编辑认证或直接应用", cfg.endpointString], NO);
    } else if (indexPath.section == PXYSectionSavedProxies) {
        NSArray<PXYProxyConfig *> *saved = [PXYProxyManager sharedManager].savedProxies;
        if (indexPath.row < (NSInteger)saved.count) {
            PXYProxyConfig *cfg = saved[indexPath.row];
            [self loadConfigIntoForm:cfg];
            PXYImpactHaptic(UIImpactFeedbackStyleLight);
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:PXYSectionManualConfig]
                          withRowAnimation:UITableViewRowAnimationNone];
            PXYShowToast(self.view, [NSString stringWithFormat:@"已载入 %@", cfg.endpointString], NO);
        }
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == PXYSectionSavedProxies;
}

- (void)tableView:(UITableView *)tableView
commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == PXYSectionSavedProxies) {
        [[PXYProxyManager sharedManager] removeProxyAtIndex:indexPath.row];
        [self.tableView reloadData];
    }
}

@end
