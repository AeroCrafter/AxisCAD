#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface AxisKernel : NSObject
- (void)cancelFlow;
- (NSDictionary<NSString *, id> *)request:(NSDictionary<NSString *, id> *)args;
@end
NS_ASSUME_NONNULL_END
