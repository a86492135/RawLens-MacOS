#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
NS_ASSUME_NONNULL_BEGIN
typedef struct {
    bool metal, demosaic, sharpen, embedded, dcp, xtrans, noise;
    int quality, tone, locked;
    bool disableChroma;
    double exposureEV;
    bool luma, preferSystem;
} RLSettings;
@interface RLFrame : NSObject
@property(nonatomic,readonly,nullable) CGImageRef image;
@property(nonatomic,readonly,nullable) CGImageRef fitImage;
@property(nonatomic,copy) NSArray<NSValue *> *focusAreas;
@property(nonatomic,copy) NSString *error;
@property(nonatomic,copy) NSString *engine;
@property(nonatomic,copy) NSArray<NSArray<NSString *> *> *rows;
@property(nonatomic,copy) NSData *bins;
@property(nonatomic) float gain;
@property(nonatomic) BOOL systemRaw;
@property(nonatomic) double ms;
@property(nonatomic, readonly) NSUInteger linearCost;
@property(nonatomic, readonly) double adjustmentMs;
@end
@interface RLRequest : NSObject
- (void)cancel;
@property(nonatomic,copy,nullable) void (^onUnpacked)(void);
@property(nonatomic, readonly) BOOL isCancelled;
- (nullable RLFrame *)adjust:(RLFrame *)previous exposure:(double)ev;
- (RLFrame *)decode:(NSString *)path settings:(RLSettings)config;
@end
FOUNDATION_EXPORT RLFrame *RLDecode(NSString *path, RLSettings config);
FOUNDATION_EXPORT NSString *RLMetalStatus(void);
FOUNDATION_EXPORT NSData * _Nullable RLPreview(NSString *path,int *flip,int edge);
@interface RLMetadata : NSObject
@property(nonatomic,copy,nullable) NSData *packet;
@property(nonatomic,copy) NSArray<NSValue *> *focusAreas;
@end
FOUNDATION_EXPORT RLMetadata * _Nullable RLReadMetadata(NSString *path);
FOUNDATION_EXPORT CGImageRef _Nullable RLReduced(NSString *path) CF_RETURNS_RETAINED;
NS_ASSUME_NONNULL_END
