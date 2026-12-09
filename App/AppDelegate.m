//
//  AppDelegate.m — 额度盒子 (QuotaDeck) 主界面
//  六张可编辑的额度卡片：VPN 订阅 / 手机流量 / 话费 / 自定义数值。
//  quotas.json 只由 Swift QDService 写入；本文件通过 QDService 读写。
//
#import "AppDelegate.h"
#import "QDService.h"
#import <math.h>

#pragma mark - Small helpers

static UIColor *QDCanvas(void) { return [UIColor colorWithRed:0.031 green:0.043 blue:0.067 alpha:1]; }
static UIColor *QDTint(void) { return [UIColor colorWithRed:0.208 green:0.843 blue:0.627 alpha:1]; }
static UIColor *QDCardSurface(void) { return [UIColor colorWithWhite:1 alpha:0.055]; }

static NSString *QDTrim(NSString *s) {
    return [(s ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static NSString *QDStr(id container, NSString *key) {
    if (![container isKindOfClass:NSDictionary.class]) return @"";
    id value = ((NSDictionary *)container)[key];
    return [value isKindOfClass:NSString.class] ? value : @"";
}
static double QDNum(id container, NSString *key) {
    if (![container isKindOfClass:NSDictionary.class]) return 0;
    id value = ((NSDictionary *)container)[key];
    double n = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0;
    return isfinite(n) && n >= 0 ? n : 0;
}
static BOOL QDBool(id container, NSString *key) {
    if (![container isKindOfClass:NSDictionary.class]) return NO;
    id value = ((NSDictionary *)container)[key];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}
static NSString *QDSource(NSDictionary *p) {
    NSString *s = QDStr(p, @"source");
    if ([s isEqual:@"subscription"] || [s isEqual:@"json"]) return s;
    return @"manual";
}
static NSString *QDHex(NSString *raw) {
    NSString *s = [QDTrim(raw) uppercaseString];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length != 6) return nil;
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEF"] invertedSet];
    if ([s rangeOfCharacterFromSet:bad].location != NSNotFound) return nil;
    return [@"#" stringByAppendingString:s];
}
static UIColor *QDColorFromHex(NSString *hex, UIColor *fallback) {
    NSString *clean = QDHex(hex);
    if (!clean) return fallback;
    unsigned int n = 0;
    [[NSScanner scannerWithString:[clean substringFromIndex:1]] scanHexInt:&n];
    return [UIColor colorWithRed:((n >> 16) & 255) / 255.0
                           green:((n >> 8) & 255) / 255.0
                            blue:(n & 255) / 255.0
                           alpha:1];
}
static BOOL QDLightBackground(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0;
    if (![color getRed:&r green:&g blue:&b alpha:NULL]) return NO;
    return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.6;
}
static NSString *QDFormatValue(double v, NSString *unit) {
    int decimals = [unit isEqual:@"元"] ? (v < 10000 ? 2 : 0) : (v >= 100 ? 1 : 2);
    NSNumberFormatter *f = [[NSNumberFormatter alloc] init];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    f.maximumFractionDigits = decimals;
    f.minimumFractionDigits = 0;
    return [f stringFromNumber:@(v)] ?: @"0";
}
static NSString *QDEditableNumber(double v) { return [NSString stringWithFormat:@"%.12g", v]; }
static double QDSaneTimestamp(double v) {
    if (!isfinite(v) || v <= 0 || v > 4102444800.0) return 0;
    return v;
}
static NSString *QDDateShort(double ts) {
    if (ts <= 0) return @"尚未更新";
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    f.dateFormat = @"MM-dd HH:mm";
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]] ?: @"";
}
static NSString *QDDateDay(double ts) {
    if (ts <= 0) return @"";
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    f.dateFormat = @"yyyy-MM-dd";
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]] ?: @"";
}
// 统一脱敏：不把 endpoint / header / token 回显到界面。
static NSString *QDSafeError(NSString *error) {
    if (!error.length) return @"";
    NSString *s = error.lowercaseString;
    if ([s containsString:@"超时"] || [s containsString:@"timed out"]) return @"请求超时";
    if ([s containsString:@"json"] || [s containsString:@"路径"] || [s containsString:@"字段"]) return @"JSON 路径或格式有误";
    if ([s containsString:@"证书"] || [s containsString:@"ssl"] || [s containsString:@"tls"]) return @"安全连接失败";
    if ([s containsString:@"401"] || [s containsString:@"403"]) return @"数据源拒绝访问";
    if ([s containsString:@"订阅"] || [s containsString:@"subscription"]) return @"订阅未返回额度信息";
    if ([s containsString:@"https"]) return @"需要 HTTPS 链接";
    if ([s containsString:@"网络"]) return @"网络不可用";
    if ([s containsString:@"过大"]) return @"响应内容过大";
    return @"更新失败";
}
static BOOL QDParseDouble(NSString *input, BOOL allowEmpty, double *out) {
    NSString *s = QDTrim(input);
    if (!s.length) { *out = 0; return allowEmpty; }
    if (![s containsString:@"."]) s = [s stringByReplacingOccurrencesOfString:@"," withString:@"."];
    NSScanner *scanner = [NSScanner scannerWithString:s];
    scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    double v = 0;
    if (![scanner scanDouble:&v] || !scanner.isAtEnd) return NO;
    if (!isfinite(v) || v < 0 || v > 1e15) return NO;
    *out = v;
    return YES;
}
static BOOL QDIsHTTPS(NSString *text) {
    NSURLComponents *c = [NSURLComponents componentsWithString:QDTrim(text)];
    if (!c) return NO;
    return [c.scheme.lowercaseString isEqual:@"https"] && c.host.length > 0 &&
           c.user.length == 0 && c.password.length == 0 && c.URL != nil;
}
static void QDShowAlert(UIViewController *vc, NSString *title, NSString *message) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                              message:message
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}

#pragma mark - Card cell

@interface QDCardCell : UITableViewCell
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, strong) UIImageView *symbolView;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *valueLabel;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, strong) UILabel *noteLabel;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIProgressView *progress;
- (void)configure:(NSDictionary *)profile index:(NSInteger)index;
@end

@implementation QDCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.contentView.backgroundColor = UIColor.clearColor;

    _panel = [[UIView alloc] init];
    _panel.layer.cornerRadius = 22;
    _panel.layer.borderWidth = 1;
    _panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:_panel];

    _symbolView = [[UIImageView alloc] init];
    _symbolView.contentMode = UIViewContentModeScaleAspectFit;
    _symbolView.translatesAutoresizingMaskIntoConstraints = NO;
    [_symbolView.widthAnchor constraintEqualToConstant:22].active = YES;
    [_symbolView.heightAnchor constraintEqualToConstant:22].active = YES;

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _titleLabel.adjustsFontForContentSizeCategory = YES;
    _titleLabel.numberOfLines = 1;

    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.tintColor = [UIColor.whiteColor colorWithAlphaComponent:0.35];
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    [chevron.widthAnchor constraintEqualToConstant:9].active = YES;

    UIStackView *titleRow = [[UIStackView alloc] initWithArrangedSubviews:@[_symbolView, _titleLabel, chevron]];
    titleRow.axis = UILayoutConstraintAxisHorizontal;
    titleRow.spacing = 9;
    titleRow.alignment = UIStackViewAlignmentCenter;

    _valueLabel = [[UILabel alloc] init];
    _valueLabel.font = [UIFont systemFontOfSize:32 weight:UIFontWeightBold];
    _valueLabel.adjustsFontForContentSizeCategory = YES;
    _valueLabel.adjustsFontSizeToFitWidth = YES;
    _valueLabel.minimumScaleFactor = 0.55;
    _valueLabel.numberOfLines = 1;

    _detailLabel = [[UILabel alloc] init];
    _noteLabel = [[UILabel alloc] init];
    _statusLabel = [[UILabel alloc] init];
    for (UILabel *label in @[_detailLabel, _noteLabel, _statusLabel]) {
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        label.adjustsFontForContentSizeCategory = YES;
        label.numberOfLines = 0;
    }

    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.layer.cornerRadius = 2;
    _progress.clipsToBounds = YES;
    _progress.translatesAutoresizingMaskIntoConstraints = NO;
    [_progress.heightAnchor constraintEqualToConstant:4].active = YES;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:
                          @[titleRow, _valueLabel, _detailLabel, _progress, _noteLabel, _statusLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 9;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_panel addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [_panel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:6],
        [_panel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-6],
        [_panel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:18],
        [_panel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-18],
        [stack.topAnchor constraintEqualToAnchor:_panel.topAnchor constant:18],
        [stack.bottomAnchor constraintEqualToAnchor:_panel.bottomAnchor constant:-18],
        [stack.leadingAnchor constraintEqualToAnchor:_panel.leadingAnchor constant:19],
        [stack.trailingAnchor constraintEqualToAnchor:_panel.trailingAnchor constant:-19]
    ]];
    return self;
}

- (void)configure:(NSDictionary *)p index:(NSInteger)index {
    UIColor *accent = QDColorFromHex(QDStr(p, @"accent"), QDTint());
    UIColor *background = QDColorFromHex(QDStr(p, @"background"), QDCanvas());
    UIColor *foreground = QDLightBackground(background) ? [UIColor colorWithWhite:0.09 alpha:1] : UIColor.whiteColor;

    self.panel.backgroundColor = background;
    self.panel.layer.borderColor = [accent colorWithAlphaComponent:0.28].CGColor;

    NSArray<NSString *> *symbols = @[@"network", @"antenna.radiowaves.left.and.right",
                                    @"yensign.circle", @"square.stack.3d.up",
                                    @"chart.bar.xaxis", @"gauge.medium"];
    UIImage *symbol = [UIImage systemImageNamed:symbols[MAX(0, MIN(5, index))]];
    self.symbolView.image = symbol ?: [UIImage systemImageNamed:@"square.grid.2x2"];
    self.symbolView.tintColor = accent;
    self.titleLabel.text = QDStr(p, @"title").length ? QDStr(p, @"title") : @"未命名卡片";
    self.titleLabel.textColor = foreground;
    self.valueLabel.textColor = accent;
    self.detailLabel.textColor = [foreground colorWithAlphaComponent:0.78];
    self.noteLabel.textColor = [foreground colorWithAlphaComponent:0.7];
    self.statusLabel.textColor = QDStr(p, @"lastError").length
        ? UIColor.systemOrangeColor
        : [foreground colorWithAlphaComponent:0.55];

    double value = QDNum(p, @"value");
    double total = QDNum(p, @"total");
    BOOL ready = QDNum(p, @"lastSuccess") > 0;
    BOOL usedMode = [QDStr(p, @"displayMode") isEqual:@"used"];
    BOOL unlimited = [QDSource(p) isEqual:@"subscription"] && total <= 0 && ready;
    NSString *unit = QDStr(p, @"unit");

    if (!ready) {
        self.valueLabel.text = @"—";
        self.detailLabel.text = [QDSource(p) isEqual:@"manual"]
            ? @"未填写 · 点开录入真实数值"
            : @"等待首次更新";
    } else if (unlimited) {
        self.valueLabel.text = @"不限量";
        self.detailLabel.text = [NSString stringWithFormat:@"已用 %@ %@ · 订阅未限制总额",
                                 QDFormatValue(value, unit), unit];
    } else if (usedMode && total <= 0) {
        self.valueLabel.text = @"—";
        self.detailLabel.text = @"缺少总额，无法计算已用";
    } else {
        double shown = usedMode ? MAX(0, total - value) : value;
        self.valueLabel.text = [NSString stringWithFormat:@"%@ %@", QDFormatValue(shown, unit), unit];
        self.detailLabel.text = total > 0
            ? [NSString stringWithFormat:@"%@ · 共 %@ %@", usedMode ? @"已用" : @"剩余",
               QDFormatValue(total, unit), unit]
            : @"剩余 · 总额未设置";
    }

    BOOL showProgress = QDBool(p, @"showProgress") && total > 0 && ready && !unlimited;
    self.progress.hidden = !showProgress;
    self.progress.progressTintColor = accent;
    self.progress.trackTintColor = [foreground colorWithAlphaComponent:0.12];
    self.progress.progress = total > 0 ? (float)MAX(0.0, MIN(1.0, (total - value) / total)) : 0;

    self.noteLabel.text = QDStr(p, @"subtitle");
    self.noteLabel.hidden = !self.noteLabel.text.length;

    NSMutableString *status = [NSMutableString string];
    double success = QDNum(p, @"lastSuccess");
    if ([QDSource(p) isEqual:@"manual"]) {
        [status appendFormat:@"手动数据 · %@", success > 0 ? [@"录入于 " stringByAppendingString:QDDateShort(success)] : @"未设置"];
    } else {
        [status appendFormat:@"%@ · %@", [QDSource(p) isEqual:@"subscription"] ? @"订阅更新" : @"API 更新",
         success > 0 ? [@"更新于 " stringByAppendingString:QDDateShort(success)] : @"尚未成功"];
        NSString *error = QDStr(p, @"lastError");
        if (error.length) {
            [status appendFormat:@"\n%@%@", QDSafeError(error), success > 0 ? @"（保留上次成功值）" : @""];
        }
    }
    double expire = QDNum(p, @"expire");
    if (expire > 0) {
        double delta = (expire - NSDate.date.timeIntervalSince1970) / 86400.0;
        NSInteger days = (NSInteger)ceil(delta);
        [status appendFormat:@"\n到期 %@ · %@", QDDateDay(expire),
         days >= 0 ? [NSString stringWithFormat:@"剩 %ld 天", (long)days] : @"已过期"];
    }
    self.statusLabel.text = status;

    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@，%@，%@",
                               self.titleLabel.text, self.valueLabel.text, self.detailLabel.text];
    self.accessibilityHint = @"双击编辑";
}
@end

#pragma mark - Editor

typedef NS_ENUM(NSInteger, QDFieldKind) {
    QDFieldKindText = 0,
    QDFieldKindNumber,
    QDFieldKindInteger,
    QDFieldKindHex,
};

@interface QDEditorController : UITableViewController <UITextFieldDelegate, UITextViewDelegate>
@property(nonatomic, copy) NSDictionary *original;
@property(nonatomic, strong) NSMutableDictionary *draft;
@property(nonatomic, strong) NSMutableDictionary<NSString *, UITextField *> *fieldMap;
@property(nonatomic, strong) UITextView *headersView;
@property(nonatomic, strong) UISegmentedControl *sourcePicker;
@property(nonatomic, strong) UISegmentedControl *modePicker;
@property(nonatomic, strong) UISwitch *progressSwitch;
@property(nonatomic, copy) void (^onSaved)(void);
@property(nonatomic) NSInteger slotIndex;
- (instancetype)initWithProfile:(NSDictionary *)profile index:(NSInteger)index;
@end

@implementation QDEditorController

- (instancetype)initWithProfile:(NSDictionary *)profile index:(NSInteger)index {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (!self) return nil;
    _original = [profile copy];
    _draft = [profile mutableCopy];
    _slotIndex = index;
    _fieldMap = [NSMutableDictionary dictionary];
    self.title = [NSString stringWithFormat:@"卡片 %ld", (long)(index + 1)];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = QDCanvas();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.08];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                          target:self
                                                                                          action:@selector(cancelTapped)];
    UIBarButtonItem *save = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave
                                                                         target:self
                                                                         action:@selector(saveTapped)];
    save.tintColor = QDTint();
    self.navigationItem.rightBarButtonItem = save;
    self.navigationController.navigationBar.tintColor = QDTint();
    if (@available(iOS 15.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = QDCanvas();
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
        self.navigationController.navigationBar.standardAppearance = appearance;
        self.navigationController.navigationBar.scrollEdgeAppearance = appearance;
    }
}

- (NSString *)source { return QDSource(self.draft); }
- (BOOL)isAutomatic { return ![self.source isEqual:@"manual"]; }
- (BOOL)isSubscription { return [self.source isEqual:@"subscription"]; }

- (NSArray<NSArray<NSString *> *> *)rows {
    NSMutableArray<NSString *> *content = [NSMutableArray arrayWithArray:@[@"title", @"subtitle", @"unit", @"source"]];
    if ([self isAutomatic]) {
        [content addObject:@"endpoint"];
        if ([self isSubscription]) {
            [content addObject:@"note-subscription"];
        } else {
            [content addObjectsFromArray:@[@"valuePath", @"totalPath", @"expirePath", @"headers", @"note-json"]];
        }
    } else {
        [content addObjectsFromArray:@[@"value", @"total"]];
    }
    [content addObject:@"mode"];
    NSArray<NSString *> *style = @[@"accent", @"background", @"showProgress", @"refreshMinutes"];
    return @[content, style];
}

- (NSString *)noteFor:(NSString *)key {
    if ([key isEqual:@"note-subscription"]) {
        return @"填机场/代理服务提供的订阅链接（https）。软件按 Clash 系 UA 重试，能读到 subscription-userinfo 或订阅体里的 STATUS 额度时自动更新；只保存链接，不内置任何账号。";
    }
    if ([key isEqual:@"note-json"]) {
        return @"任意返回 JSON 的 HTTPS 地址。用点号路径取字段，例如 data.remaining、result.quota.left，数组写 items.0.value。数值单位需与卡片单位一致。";
    }
    if ([key isEqual:@"valuePath"]) return @"当前值所在路径；订阅模式固定按 GiB 换算。";
    if ([key isEqual:@"refreshMinutes"]) return @"15–360 分钟。iOS 实际调度不精确；打开 App 或点右上角刷新可立即更新。";
    return @"";
}

- (CGFloat)noteHeight:(NSString *)key {
    NSString *note = [self noteFor:key];
    if (!note.length) return 0;
    CGFloat width = MAX(200, self.tableView.bounds.size.width - 70);
    CGRect rect = [note boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                     options:NSStringDrawingUsesLineFragmentOrigin
                                  attributes:@{NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1]}
                                     context:nil];
    return ceil(rect.size.height) + 10;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self rows][section].count; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"内容与数据源" : @"外观与刷新";
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    UIView *view = [[UIView alloc] init];
    UILabel *label = [[UILabel alloc] init];
    label.text = [self tableView:tableView titleForHeaderInSection:section];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    label.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.55];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
        [label.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-3]
    ]];
    return view;
}

- (UITableViewCell *)textCellForKey:(NSString *)key kind:(QDFieldKind)kind tableView:(UITableView *)tableView {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"text"];
    UITextField *field = nil;
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"text"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = QDCardSurface();
        field = [[UITextField alloc] init];
        field.textColor = UIColor.whiteColor;
        field.tintColor = QDTint();
        field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        field.adjustsFontForContentSizeCategory = YES;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.delegate = self;
        field.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:field];
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [field.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [field.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:6],
            [field.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-6],
            [field.heightAnchor constraintGreaterThanOrEqualToConstant:34]
        ]];
    } else {
        field = cell.contentView.subviews.firstObject;
    }
    self.fieldMap[key] = field;
    field.tag = (NSInteger)kind;
    switch (kind) {
        case QDFieldKindNumber: field.keyboardType = UIKeyboardTypeDecimalPad; break;
        case QDFieldKindInteger: field.keyboardType = UIKeyboardTypeNumberPad; break;
        default: field.keyboardType = UIKeyboardTypeDefault; break;
    }
    field.returnKeyType = UIReturnKeyDone;
    field.text = [self displayValue:key];
    field.placeholder = [self placeholder:key];
    field.accessibilityLabel = [self label:key];
    return cell;
}

- (NSString *)label:(NSString *)key {
    NSDictionary *labels = @{
        @"title": @"标题", @"subtitle": @"副标题", @"unit": @"单位",
        @"endpoint": @"数据链接", @"valuePath": @"当前值路径", @"totalPath": @"总额路径",
        @"expirePath": @"到期时间路径", @"value": @"剩余数值", @"total": @"总额度",
        @"accent": @"强调色", @"background": @"背景色", @"refreshMinutes": @"刷新间隔（分钟）",
    };
    return labels[key] ?: key;
}

- (NSString *)displayValue:(NSString *)key {
    if ([key isEqual:@"refreshMinutes"]) return [NSString stringWithFormat:@"%ld", (long)MAX(15, (NSInteger)QDNum(self.draft, key))];
    if ([key isEqual:@"value"] || [key isEqual:@"total"]) return QDEditableNumber(QDNum(self.draft, key));
    return QDStr(self.draft, key);
}

- (NSString *)placeholder:(NSString *)key {
    NSDictionary *p = @{
        @"title": @"例如 VPN 剩余", @"subtitle": @"例如 年付套餐", @"unit": @"GB",
        @"endpoint": @"https://…", @"valuePath": @"data.remaining",
        @"totalPath": @"data.total（可留空）", @"expirePath": @"data.expire（可留空）",
        @"value": @"0", @"total": @"0", @"accent": @"#35D7A0",
        @"background": @"#111827", @"refreshMinutes": @"30",
    };
    return p[key] ?: @"";
}

- (UITableViewCell *)selectionCell:(NSString *)key extra:(NSString *)extra {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = [self label:key];
    cell.textLabel.textColor = UIColor.whiteColor;
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.text = extra;
    cell.detailTextLabel.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.5];
    cell.detailTextLabel.numberOfLines = 2;
    cell.backgroundColor = QDCardSurface();
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *key = [self rows][indexPath.section][indexPath.row];

    if ([key isEqual:@"source"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = QDCardSurface();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        self.sourcePicker = [[UISegmentedControl alloc] initWithItems:@[@"手动填写", @"订阅链接", @"JSON API"]];
        self.sourcePicker.selectedSegmentIndex = [self isSubscription] ? 1 : ([self.source isEqual:@"json"] ? 2 : 0);
        self.sourcePicker.tintColor = QDTint();
        self.sourcePicker.translatesAutoresizingMaskIntoConstraints = NO;
        [self.sourcePicker addTarget:self action:@selector(sourceChanged) forControlEvents:UIControlEventValueChanged];
        [cell.contentView addSubview:self.sourcePicker];
        [NSLayoutConstraint activateConstraints:@[
            [self.sourcePicker.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [self.sourcePicker.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [self.sourcePicker.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [self.sourcePicker.heightAnchor constraintEqualToConstant:34]
        ]];
        return cell;
    }

    if ([key isEqual:@"mode"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = QDCardSurface();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UILabel *label = [[UILabel alloc] init];
        label.text = @"显示";
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        self.modePicker = [[UISegmentedControl alloc] initWithItems:@[@"剩余", @"已用"]];
        self.modePicker.selectedSegmentIndex = [QDStr(self.draft, @"displayMode") isEqual:@"used"] ? 1 : 0;
        self.modePicker.tintColor = QDTint();
        self.modePicker.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:label];
        [cell.contentView addSubview:self.modePicker];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [label.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [self.modePicker.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [self.modePicker.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [self.modePicker.widthAnchor constraintEqualToConstant:130],
            [self.modePicker.heightAnchor constraintEqualToConstant:32]
        ]];
        return cell;
    }

    if ([key isEqual:@"showProgress"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = QDCardSurface();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"显示进度条";
        cell.textLabel.textColor = UIColor.whiteColor;
        self.progressSwitch = [[UISwitch alloc] init];
        self.progressSwitch.on = QDBool(self.draft, @"showProgress");
        self.progressSwitch.onTintColor = QDTint();
        cell.accessoryView = self.progressSwitch;
        return cell;
    }

    if ([key isEqual:@"headers"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = QDCardSurface();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UILabel *label = [[UILabel alloc] init];
        label.text = @"附加请求头（每行 Key: Value，可空）";
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
        label.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.55];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        UIFont *mono = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
        self.headersView = [[UITextView alloc] init];
        self.headersView.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
        self.headersView.layer.cornerRadius = 10;
        self.headersView.textColor = UIColor.whiteColor;
        self.headersView.font = mono;
        self.headersView.keyboardType = UIKeyboardTypeDefault;
        self.headersView.autocorrectionType = UITextAutocorrectionTypeNo;
        self.headersView.autocapitalizationType = UITextAutocapitalizationTypeNone;
        self.headersView.delegate = self;
        self.headersView.translatesAutoresizingMaskIntoConstraints = NO;
        self.headersView.text = [self headersText];
        [cell.contentView addSubview:label];
        [cell.contentView addSubview:self.headersView];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [label.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [label.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:10],
            [self.headersView.topAnchor constraintEqualToAnchor:label.bottomAnchor constant:6],
            [self.headersView.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:12],
            [self.headersView.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-12],
            [self.headersView.heightAnchor constraintEqualToConstant:86],
            [self.headersView.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10]
        ]];
        return cell;
    }

    if ([key hasPrefix:@"note-"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = UIColor.clearColor;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UILabel *label = [[UILabel alloc] init];
        label.text = [self noteFor:key];
        label.numberOfLines = 0;
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
        label.textColor = [UIColor.whiteColor colorWithAlphaComponent:0.46];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
            [label.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
            [label.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:2],
            [label.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-6]
        ]];
        return cell;
    }

    QDFieldKind kind = QDFieldKindText;
    if ([key isEqual:@"value"] || [key isEqual:@"total"]) kind = QDFieldKindNumber;
    if ([key isEqual:@"refreshMinutes"]) kind = QDFieldKindInteger;
    if ([key isEqual:@"accent"] || [key isEqual:@"background"]) kind = QDFieldKindHex;
    return [self textCellForKey:key kind:kind tableView:tableView];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *key = [self rows][indexPath.section][indexPath.row];
    if ([key hasPrefix:@"note-"]) return [self noteHeight:key];
    if ([key isEqual:@"headers"]) return 150;
    if ([key isEqual:@"source"] || [key isEqual:@"mode"]) return 58;
    return UITableViewAutomaticDimension;
}

- (void)sourceChanged {
    switch (self.sourcePicker.selectedSegmentIndex) {
        case 1: self.draft[@"source"] = @"subscription"; self.draft[@"unit"] = @"GB"; break;
        case 2: self.draft[@"source"] = @"json"; break;
        default: self.draft[@"source"] = @"manual"; break;
    }
    [self.fieldMap removeAllObjects];
    [self.tableView reloadData];
}

#pragma mark Editing state

- (NSString *)headersText {
    NSArray *keys = @[@"Authorization", @"X-Api-Key", @"Cookie"];
    NSMutableArray *lines = [NSMutableArray array];
    NSDictionary *headers = [self.draft[@"headers"] isKindOfClass:NSDictionary.class] ? self.draft[@"headers"] : @{};
    for (NSString *key in keys) {
        if ([headers[key] isKindOfClass:NSString.class] && [headers[key] length]) {
            [lines addObject:[NSString stringWithFormat:@"%@: %@", key, headers[key]]];
        }
    }
    return [lines componentsJoinedByString:@"\n"];
}

- (void)captureFields {
    for (NSString *key in self.fieldMap) {
        UITextField *field = self.fieldMap[key];
        NSString *text = QDTrim(field.text);
        if ([key isEqual:@"refreshMinutes"]) {
            NSInteger n = text.integerValue;
            self.draft[key] = @(MAX(15, MIN(360, n)));
        } else if ([key isEqual:@"value"] || [key isEqual:@"total"]) {
            double v = 0;
            if ([self parseNumber:text into:&v]) self.draft[key] = @(v);
        } else {
            self.draft[key] = text;
        }
    }
    if (self.headersView && [self isAutomatic] && ![self isSubscription]) {
        NSMutableDictionary *headers = [NSMutableDictionary dictionary];
        for (NSString *line in [self.headersView.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location == NSNotFound) continue;
            NSString *name = QDTrim([line substringToIndex:colon.location]);
            NSString *value = QDTrim([line substringFromIndex:colon.location + 1]);
            if (name.length && value.length) headers[name] = value;
        }
        self.draft[@"headers"] = headers;
    }
    if (self.modePicker) self.draft[@"displayMode"] = self.modePicker.selectedSegmentIndex == 1 ? @"used" : @"remaining";
    if (self.progressSwitch) self.draft[@"showProgress"] = @(self.progressSwitch.isOn);
}

- (BOOL)parseNumber:(NSString *)text into:(double *)out {
    NSString *s = QDTrim(text);
    if (!s.length) { *out = 0; return YES; }
    if (![s containsString:@"."]) s = [s stringByReplacingOccurrencesOfString:@"," withString:@"."];
    NSScanner *scanner = [NSScanner scannerWithString:s];
    scanner.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    double v = 0;
    if (![scanner scanDouble:&v] || !scanner.isAtEnd) return NO;
    if (!isfinite(v) || v < 0 || v > 1e15) return NO;
    *out = v;
    return YES;
}

- (void)cancelTapped { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)saveTapped {
    [self.view endEditing:YES];
    [self captureFields];
    NSMutableDictionary *draft = [self.draft mutableCopy];
    draft[@"title"] = QDTrim(QDStr(draft, @"title"));
    draft[@"subtitle"] = QDTrim(QDStr(draft, @"subtitle"));
    draft[@"unit"] = QDTrim(QDStr(draft, @"unit"));
    if (![draft[@"unit"] length]) draft[@"unit"] = @"GB";
    draft[@"accent"] = QDHex(QDStr(draft, @"accent")) ?: @"#35D7A0";
    draft[@"background"] = QDHex(QDStr(draft, @"background")) ?: @"#111827";
    if (![draft[@"title"] length]) { QDShowAlert(self, @"需要标题", @"请给这张卡片填一个标题。"); return; }

    BOOL automatic = ![QDSource(draft) isEqual:@"manual"];
    if (automatic) {
        if (![draft[@"endpoint"] length]) { QDShowAlert(self, @"缺少链接", @"订阅/API 模式需要填 https 链接。"); return; }
        if (!QDIsHTTPS(draft[@"endpoint"])) { QDShowAlert(self, @"链接无效", @"只接受 https 链接，且不能带用户名或密码。"); return; }
        if ([QDSource(draft) isEqual:@"json"] && ![QDStr(draft, @"valuePath") length]) {
            QDShowAlert(self, @"缺少取值路径", @"JSON 模式需要填当前值路径，例如 data.remaining。"); return;
        }
        if (automatic) {
            draft[@"expire"] = @(QDSaneTimestamp(QDNum(draft, @"expire")));
            draft[@"refreshMinutes"] = @(MAX(15, MIN(360, (NSInteger)QDNum(draft, @"refreshMinutes"))));
        }
    } else {
        draft[@"endpoint"] = @"";
        draft[@"headers"] = @{};
        draft[@"lastSuccess"] = @([[NSDate date] timeIntervalSince1970]);
        draft[@"lastAttempt"] = draft[@"lastSuccess"];
        draft[@"lastError"] = @"";
        draft[@"refreshMinutes"] = @(MAX(15, MIN(360, (NSInteger)QDNum(draft, @"refreshMinutes"))));
    }

    NSArray<NSDictionary *> *stored = [QDService storedProfiles];
    if (!stored.count) { QDShowAlert(self, @"读取失败", @"共享配置不可读"); return; }
    NSMutableArray *all = [stored mutableCopy];
    NSInteger found = NSNotFound;
    for (NSInteger i = 0; i < all.count; i++) if ([QDStr(all[i], @"id") isEqual:QDStr(draft, @"id")]) { found = i; break; }
    if (found == NSNotFound) { QDShowAlert(self, @"保存失败", @"未找到对应的卡片槽位。"); return; }
    all[found] = draft;
    NSString *failure = [QDService saveProfiles:all];
    if (failure.length) { QDShowAlert(self, @"保存失败", failure); return; }
    if (self.onSaved) self.onSaved();
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark UITextFieldDelegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField { [textField resignFirstResponder]; return YES; }
- (void)textFieldDidEndEditing:(UITextField *)textField {}
@end

#pragma mark - Home

@interface QDHomeController : UITableViewController
@property(nonatomic, copy) NSArray<NSDictionary *> *profiles;
@property(nonatomic, strong) UIBarButtonItem *refreshItem;
@property(nonatomic) BOOL busy;
@property(nonatomic) BOOL didShowError;
- (void)reloadProfiles;
@end

@implementation QDHomeController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"额度盒子";
    self.view.backgroundColor = QDCanvas();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = QDCanvas();
    self.tableView.contentInset = UIEdgeInsetsMake(6, 0, 28, 0);
    self.refreshItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
                                                        style:UIBarButtonItemStylePlain
                                                       target:self
                                                       action:@selector(refreshAll)];
    self.refreshItem.tintColor = QDTint();
    UIBarButtonItem *help = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"questionmark.circle"]
                                                             style:UIBarButtonItemStylePlain
                                                            target:self
                                                            action:@selector(showHelp)];
    help.tintColor = QDTint();
    self.navigationItem.rightBarButtonItems = @[self.refreshItem, help];
    self.tableView.refreshControl = [[UIRefreshControl alloc] init];
    self.tableView.refreshControl.tintColor = QDTint();
    [self.tableView.refreshControl addTarget:self action:@selector(refreshAll) forControlEvents:UIControlEventValueChanged];
    if (@available(iOS 15.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = QDCanvas();
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
        appearance.largeTitleTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
        self.navigationController.navigationBar.standardAppearance = appearance;
        self.navigationController.navigationBar.scrollEdgeAppearance = appearance;
    }
    [self reloadProfiles];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self reloadProfiles];
}

- (void)reloadProfiles {
    NSError *error = nil;
    NSArray<NSDictionary *> *profiles = [QDService effectiveProfiles];
    if (profiles.count == 6) {
        self.profiles = profiles;
        self.navigationItem.prompt = nil;
    } else {
        self.navigationItem.prompt = error.localizedDescription ?: @"共享配置不可读";
    }
    [self.tableView reloadData];
    if (!self.didShowError && self.navigationItem.prompt.length) {
        self.didShowError = YES;
        QDShowAlert(self, @"读取配置失败", self.navigationItem.prompt);
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.profiles.count; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewAutomaticDimension;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    QDCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"card"];
    if (!cell) cell = [[QDCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"card"];
    [cell configure:self.profiles[indexPath.row] index:indexPath.row];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *profile = self.profiles[indexPath.row];
    QDEditorController *editor = [[QDEditorController alloc] initWithProfile:profile index:indexPath.row];
    __weak typeof(self) weakSelf = self;
    editor.onSaved = ^{
        __strong typeof(weakSelf) self = weakSelf;
        [self reloadProfiles];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    if (@available(iOS 15.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = QDCanvas();
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
        nav.navigationBar.standardAppearance = appearance;
        nav.navigationBar.scrollEdgeAppearance = appearance;
    }
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)refreshAll {
    if (self.busy) return;
    self.busy = YES;
    self.refreshItem.enabled = NO;
    [self.refreshItem setImage:[UIImage systemImageNamed:@"hourglass"]];
    __weak typeof(self) weakSelf = self;
    [QDService refreshWithCompletion:^(NSString *summary) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (!self) return;
            self.busy = NO;
            self.refreshItem.enabled = YES;
            [self.refreshItem setImage:[UIImage systemImageNamed:@"arrow.clockwise"]];
            [self.tableView.refreshControl endRefreshing];
            [self reloadProfiles];
            if (summary.length) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"刷新完成"
                                                                               message:summary
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }
        });
    }];
}

- (void)showHelp {
    NSString *message =
    @"1. 点任意卡片即可编辑标题、数据来源、单位、配色和刷新间隔。\n"
    @"2. 数据来源三种：手动填写、订阅链接、JSON API。\n"
    @"3. 订阅链接支持 V2Board/SSPanel/Xboard 的 subscription-userinfo 响应头，也兼容订阅体/base64 里的 STATUS 行。\n"
    @"4. 话费、运营商剩余流量若没有可用的个人 API，就选手动填写；软件不会伪造实时数据。\n"
    @"5. 添加桌面组件：长按桌面 → 左上角 + → 搜「额度盒子」→ 选卡片 1~6 或额度总览。\n"
    @"6. 组件刷新由 iOS 调度（通常 ≥15 分钟）；打开 App 或下拉可立即刷新。";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"使用说明"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - App delegate

@interface AppDelegate ()
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    QDHomeController *home = [[QDHomeController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:home];
    nav.navigationBar.prefersLargeTitles = NO;
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.window.rootViewController = nav;
    self.window.backgroundColor = QDCanvas();
    [self.window makeKeyAndVisible];
    return YES;
}

- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options {
    // quotadeck://edit/slotN 或 quotadeck://dashboard：直接打开编辑页。
    if ([[url.scheme lowercaseString] isEqualToString:@"quotadeck"]) {
        NSString *slot = url.pathComponents.count > 1 ? url.pathComponents[1] : @"";
        UIViewController *top = self.window.rootViewController;
        if ([top isKindOfClass:UINavigationController.class]) top = [(UINavigationController *)top topViewController];
        if ([top isKindOfClass:QDHomeController.class]) {
            [top dismissViewControllerAnimated:NO completion:nil];
            if ([slot hasPrefix:@"slot"]) {
                NSInteger index = MAX(0, MIN(5, slot.integerValue - 1));
                [(QDHomeController *)top reloadProfiles];
                NSArray *profiles = [(QDHomeController *)top profiles];
                if (index < (NSInteger)profiles.count) {
                    NSDictionary *profile = profiles[index];
                    QDEditorController *editor = [[QDEditorController alloc] initWithProfile:profile index:index];
                    QDHomeController *home = (QDHomeController *)top;
                    editor.onSaved = ^{ [home reloadProfiles]; };
                    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
                    nav.modalPresentationStyle = UIModalPresentationFormSheet;
                    [top presentViewController:nav animated:YES completion:nil];
                }
            }
        }
    }
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    [QDService refreshWithCompletion:^(NSString *summary) { (void)summary; }];
}

@end
