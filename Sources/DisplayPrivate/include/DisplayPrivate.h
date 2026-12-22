#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// MARK: - DDC over IOAVService (Apple Silicon)

@interface DPAVService : NSObject
@property (readonly) uint32_t vendor;
@property (readonly) uint32_t product;
@property (readonly) uint32_t serial;
@property (readonly, copy) NSString *productName;
- (BOOL)writeI2CChip:(uint8_t)chip offset:(uint8_t)offset data:(NSData *)data;
- (nullable NSData *)readI2CChip:(uint8_t)chip offset:(uint8_t)offset length:(uint32_t)length;
@end

NSArray<DPAVService *> *DPEnumerateExternalAVServices(void);

// MARK: - Built-in display brightness (DisplayServices)

BOOL DPBuiltinBrightnessAvailable(CGDirectDisplayID display);
float DPGetBuiltinBrightness(CGDirectDisplayID display);
BOOL DPSetBuiltinBrightness(CGDirectDisplayID display, float value);

// MARK: - Rotation (MonitorPanel)

BOOL DPCanChangeOrientation(CGDirectDisplayID display);
int DPGetOrientation(CGDirectDisplayID display);
BOOL DPSetOrientation(CGDirectDisplayID display, int degrees);

// MARK: - Enable / disable (SkyLight)

BOOL DPDisplayEnableAvailable(void);
CGError DPConfigureDisplayEnabled(CGDisplayConfigRef config, CGDirectDisplayID display, BOOL enabled);

// MARK: - Virtual displays (CGVirtualDisplay)

BOOL DPVirtualDisplaysAvailable(void);

@interface DPVirtualDisplay : NSObject
@property (readonly) CGDirectDisplayID displayID;
- (nullable instancetype)initWithName:(NSString *)name
                          pixelWidth:(NSUInteger)pixelWidth
                         pixelHeight:(NSUInteger)pixelHeight
                               hiDPI:(BOOL)hiDPI
                         refreshRate:(double)refreshRate
                              serial:(uint32_t)serial
                         widthMillimeters:(double)widthMM
                        heightMillimeters:(double)heightMM;
@end

NS_ASSUME_NONNULL_END
