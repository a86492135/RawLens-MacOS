#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
NS_ASSUME_NONNULL_BEGIN
typedef struct {
    bool metal, demosaic, sharpen, embedded, dcp, xtrans, noise;
    int quality, tone, locked;
    bool disableChroma;
    int exposureThirds;
    bool luma;
} RLSettings;
@interface RLFrame : NSObject
@property(nonatomic,readonly,nullable) CGImageRef image;
@property(nonatomic,copy) NSString *error;
@property(nonatomic,copy) NSString *engine;
@property(nonatomic,copy) NSArray<NSArray<NSString *> *> *rows;
@property(nonatomic,copy) NSData *bins;
@property(nonatomic) float gain;
@property(nonatomic) double ms;
@end
@interface RLRequest : NSObject
- (void)cancel;
- (RLFrame *)decode:(NSString *)path settings:(RLSettings)config;
@end
FOUNDATION_EXPORT RLFrame *RLDecode(NSString *path, RLSettings config);
FOUNDATION_EXPORT NSString *RLMetalStatus(void);
FOUNDATION_EXPORT NSData * _Nullable RLPreview(NSString *path,int *flip);
FOUNDATION_EXPORT CGImageRef _Nullable RLReduced(NSString *path) CF_RETURNS_RETAINED;
NS_ASSUME_NONNULL_END
