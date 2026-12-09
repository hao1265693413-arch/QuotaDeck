#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Implemented by Shared/QDStore.swift as @objc(QDService).
@interface QDService : NSObject
+ (NSArray<NSDictionary *> *)defaultProfiles;
+ (NSArray<NSDictionary *> *)storedProfiles;
+ (NSArray<NSDictionary *> *)effectiveProfiles;
+ (void)reloadWidgets;
+ (nullable NSString *)saveProfiles:(NSArray<NSDictionary *> *)profiles;
+ (void)refreshWithCompletion:(void (^)(NSString *summary))completion;
@end
NS_ASSUME_NONNULL_END
