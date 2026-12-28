#import "PXYNetworkDetailViewController.h"
#import "PXYNetworkInfoProvider.h"
#import "PXYUtil.h"

@interface PXYNetworkDetailViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSArray<PXYNetworkInfoSection *> *sections;
@end

@implementation PXYNetworkDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"网络详情";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    UIBarButtonItem *refreshItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
                                                                    style:UIBarButtonItemStylePlain
                                                                   target:self
                                                                   action:@selector(reloadNetworkInfo)];
    self.navigationItem.rightBarButtonItem = refreshItem;

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;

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

    [self reloadNetworkInfo];
}

- (void)handlePullToRefresh:(UIRefreshControl *)sender {
    [self reloadNetworkInfo];
    [sender endRefreshing];
}

- (void)reloadNetworkInfo {
    self.sections = [PXYNetworkInfoProvider fetchAllNetworkSections];
    [self.tableView reloadData];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.sections[section].items.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sections[section].headerTitle;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"点击任意条目可复制内容到剪贴板";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *const kCellID = @"PXYNetworkInfoCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:kCellID];
        cell.detailTextLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightRegular];
        cell.detailTextLabel.numberOfLines = 0;
    }

    PXYNetworkInfoItem *item = self.sections[indexPath.section].items[indexPath.row];
    cell.textLabel.text = item.title;
    cell.detailTextLabel.text = item.value;
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    PXYNetworkInfoItem *item = self.sections[indexPath.section].items[indexPath.row];
    if (item.value.length > 0) {
        [UIPasteboard generalPasteboard].string = item.value;
        PXYImpactHaptic(UIImpactFeedbackStyleLight);
        PXYShowToast(self.view, [NSString stringWithFormat:@"已复制 %@", item.value], NO);
    }
}

@end
