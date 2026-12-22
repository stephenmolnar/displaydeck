#import "DisplayPrivate.h"
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>

// MARK: - IOAVService

typedef CFTypeRef IOAVServiceRef;
typedef IOAVServiceRef (*IOAVServiceCreateWithServiceFn)(CFAllocatorRef, io_service_t);
typedef IOReturn (*IOAVServiceWriteI2CFn)(IOAVServiceRef, uint32_t, uint32_t, void *, uint32_t);
typedef IOReturn (*IOAVServiceReadI2CFn)(IOAVServiceRef, uint32_t, uint32_t, void *, uint32_t);

static IOAVServiceCreateWithServiceFn sAVCreate;
static IOAVServiceWriteI2CFn sAVWrite;
static IOAVServiceReadI2CFn sAVRead;

static void DPLoadAV(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (!h) return;
        sAVCreate = (IOAVServiceCreateWithServiceFn)dlsym(h, "IOAVServiceCreateWithService");
        sAVWrite = (IOAVServiceWriteI2CFn)dlsym(h, "IOAVServiceWriteI2C");
        sAVRead = (IOAVServiceReadI2CFn)dlsym(h, "IOAVServiceReadI2C");
    });
}

static uint32_t DPEISAFromString(NSString *s) {
    if (s.length != 3) return 0;
    uint32_t v = 0;
    for (NSUInteger i = 0; i < 3; i++) {
        unichar c = [s characterAtIndex:i];
        v = (v << 5) | (uint32_t)((c - 64) & 0x1F);
    }
    return v;
}

static uint32_t DPNumber(id obj) {
    if ([obj isKindOfClass:[NSNumber class]]) return [(NSNumber *)obj unsignedIntValue];
    return 0;
}

@implementation DPAVService {
    IOAVServiceRef _service;
}

- (instancetype)initWithService:(IOAVServiceRef)service attributes:(NSDictionary *)attrs {
    if ((self = [super init])) {
        _service = service;
        NSDictionary *pa = attrs[@"ProductAttributes"];
        id man = pa[@"ManufacturerID"];
        if ([man isKindOfClass:[NSString class]]) _vendor = DPEISAFromString(man);
        else _vendor = DPNumber(man);
        if (_vendor == 0) _vendor = DPNumber(pa[@"LegacyManufacturerID"]);
        _product = DPNumber(pa[@"ProductID"]);
        _serial = DPNumber(pa[@"SerialNumber"]);
        id name = pa[@"ProductName"];
        _productName = [name isKindOfClass:[NSString class]] ? [name copy] : @"";
    }
    return self;
}

- (void)dealloc {
    if (_service) CFRelease(_service);
}

- (BOOL)writeI2CChip:(uint8_t)chip offset:(uint8_t)offset data:(NSData *)data {
    if (!sAVWrite) return NO;
    NSMutableData *buf = [data mutableCopy];
    return sAVWrite(_service, chip, offset, buf.mutableBytes, (uint32_t)buf.length) == kIOReturnSuccess;
}

- (NSData *)readI2CChip:(uint8_t)chip offset:(uint8_t)offset length:(uint32_t)length {
    if (!sAVRead) return nil;
    NSMutableData *buf = [NSMutableData dataWithLength:length];
    if (sAVRead(_service, chip, offset, buf.mutableBytes, length) != kIOReturnSuccess) return nil;
    return buf;
}

@end

NSArray<DPAVService *> *DPEnumerateExternalAVServices(void) {
    DPLoadAV();
    NSMutableArray *result = [NSMutableArray array];
    if (!sAVCreate) return result;

    io_registry_entry_t root = IORegistryGetRootEntry(kIOMainPortDefault);
    io_iterator_t it = 0;
    if (IORegistryEntryCreateIterator(root, kIOServicePlane, kIORegistryIterateRecursively, &it) != KERN_SUCCESS) {
        IOObjectRelease(root);
        return result;
    }
    NSDictionary *lastAttrs = nil;
    io_registry_entry_t entry;
    while ((entry = IOIteratorNext(it))) {
        io_name_t name;
        if (IORegistryEntryGetName(entry, name) == KERN_SUCCESS) {
            NSString *n = @(name);
            if ([n isEqualToString:@"AppleCLCD2"] || [n isEqualToString:@"IOMobileFramebufferShim"]) {
                CFTypeRef attrs = IORegistryEntrySearchCFProperty(entry, kIOServicePlane, CFSTR("DisplayAttributes"), kCFAllocatorDefault, kIORegistryIterateRecursively);
                lastAttrs = attrs ? CFBridgingRelease(attrs) : nil;
            } else if ([n isEqualToString:@"DCPAVServiceProxy"]) {
                CFTypeRef loc = IORegistryEntrySearchCFProperty(entry, kIOServicePlane, CFSTR("Location"), kCFAllocatorDefault, kIORegistryIterateRecursively);
                NSString *location = loc ? CFBridgingRelease(loc) : nil;
                if ([location isEqual:@"External"] && lastAttrs) {
                    IOAVServiceRef svc = sAVCreate(kCFAllocatorDefault, entry);
                    if (svc) [result addObject:[[DPAVService alloc] initWithService:svc attributes:lastAttrs]];
                }
                lastAttrs = nil;
            }
        }
        IOObjectRelease(entry);
    }
    IOObjectRelease(it);
    IOObjectRelease(root);
    return result;
}

// MARK: - DisplayServices

typedef int (*DSGetFn)(CGDirectDisplayID, float *);
typedef int (*DSSetFn)(CGDirectDisplayID, float);
typedef bool (*DSCanFn)(CGDirectDisplayID);
static DSGetFn sDSGet;
static DSSetFn sDSSet;
static DSCanFn sDSCan;

static void DPLoadDS(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
        if (!h) return;
        sDSGet = (DSGetFn)dlsym(h, "DisplayServicesGetBrightness");
        sDSSet = (DSSetFn)dlsym(h, "DisplayServicesSetBrightness");
        sDSCan = (DSCanFn)dlsym(h, "DisplayServicesCanChangeBrightness");
    });
}

BOOL DPBuiltinBrightnessAvailable(CGDirectDisplayID display) {
    DPLoadDS();
    if (!sDSGet || !sDSSet) return NO;
    if (sDSCan) return sDSCan(display);
    return CGDisplayIsBuiltin(display);
}

float DPGetBuiltinBrightness(CGDirectDisplayID display) {
    DPLoadDS();
    float v = -1;
    if (sDSGet && sDSGet(display, &v) == 0) return v;
    return -1;
}

BOOL DPSetBuiltinBrightness(CGDirectDisplayID display, float value) {
    DPLoadDS();
    return sDSSet && sDSSet(display, value) == 0;
}

// MARK: - MonitorPanel

@interface NSObject (DPMonitorPanel)
- (id)displayWithID:(int)displayID;
- (BOOL)canChangeOrientation;
- (int)orientation;
- (void)setOrientation:(int)orientation;
@end

static id DPMPDisplay(CGDirectDisplayID display) {
    static id mgr;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY);
        Class cls = NSClassFromString(@"MPDisplayMgr");
        if (cls) mgr = [[cls alloc] init];
    });
    if (!mgr || ![mgr respondsToSelector:@selector(displayWithID:)]) return nil;
    return [mgr displayWithID:(int)display];
}

BOOL DPCanChangeOrientation(CGDirectDisplayID display) {
    id d = DPMPDisplay(display);
    return d && [d respondsToSelector:@selector(canChangeOrientation)] && [d canChangeOrientation];
}

int DPGetOrientation(CGDirectDisplayID display) {
    return (int)CGDisplayRotation(display);
}

BOOL DPSetOrientation(CGDirectDisplayID display, int degrees) {
    id d = DPMPDisplay(display);
    if (!d || ![d respondsToSelector:@selector(setOrientation:)]) return NO;
    [d setOrientation:degrees];
    return YES;
}

// MARK: - SkyLight

typedef CGError (*CGSConfigureDisplayEnabledFn)(CGDisplayConfigRef, CGDirectDisplayID, bool);
static CGSConfigureDisplayEnabledFn DPEnabledFn(void) {
    static CGSConfigureDisplayEnabledFn fn;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        fn = (CGSConfigureDisplayEnabledFn)dlsym(RTLD_DEFAULT, "SLSConfigureDisplayEnabled");
        if (!fn) fn = (CGSConfigureDisplayEnabledFn)dlsym(RTLD_DEFAULT, "CGSConfigureDisplayEnabled");
    });
    return fn;
}

BOOL DPDisplayEnableAvailable(void) { return DPEnabledFn() != NULL; }

CGError DPConfigureDisplayEnabled(CGDisplayConfigRef config, CGDirectDisplayID display, BOOL enabled) {
    CGSConfigureDisplayEnabledFn fn = DPEnabledFn();
    if (!fn) return kCGErrorNotImplemented;
    return fn(config, display, enabled);
}

// MARK: - CGVirtualDisplay

@interface NSObject (DPVirtual)
- (void)setQueue:(dispatch_queue_t)queue;
- (void)setName:(NSString *)name;
- (void)setMaxPixelsWide:(unsigned int)v;
- (void)setMaxPixelsHigh:(unsigned int)v;
- (void)setSizeInMillimeters:(CGSize)size;
- (void)setSerialNum:(unsigned int)v;
- (void)setProductID:(unsigned int)v;
- (void)setVendorID:(unsigned int)v;
- (void)setTerminationHandler:(void (^)(id, id))handler;
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h refreshRate:(double)r;
- (void)setModes:(NSArray *)modes;
- (void)setHiDPI:(unsigned int)v;
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
@end

BOOL DPVirtualDisplaysAvailable(void) {
    return NSClassFromString(@"CGVirtualDisplay") != nil;
}

@implementation DPVirtualDisplay {
    id _display;
}

- (instancetype)initWithName:(NSString *)name pixelWidth:(NSUInteger)pw pixelHeight:(NSUInteger)ph hiDPI:(BOOL)hiDPI refreshRate:(double)rate serial:(uint32_t)serial widthMillimeters:(double)wmm heightMillimeters:(double)hmm {
    if (!(self = [super init])) return nil;
    Class descCls = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeCls = NSClassFromString(@"CGVirtualDisplayMode");
    Class setCls = NSClassFromString(@"CGVirtualDisplaySettings");
    Class dispCls = NSClassFromString(@"CGVirtualDisplay");
    if (!descCls || !modeCls || !setCls || !dispCls) return nil;

    id desc = [[descCls alloc] init];
    [desc setQueue:dispatch_get_main_queue()];
    [desc setName:name];
    [desc setMaxPixelsWide:(unsigned int)pw];
    [desc setMaxPixelsHigh:(unsigned int)ph];
    [desc setSizeInMillimeters:CGSizeMake(wmm, hmm)];
    [desc setSerialNum:serial];
    [desc setProductID:0xDD01];
    [desc setVendorID:0xDDEC];
    [desc setTerminationHandler:^(id a, id b) {}];

    id display = [[dispCls alloc] initWithDescriptor:desc];
    if (!display) return nil;

    NSMutableArray *modes = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    double scales[] = {1.0, 0.9, 0.85, 0.8, 0.75, 0.7, 0.66, 0.6, 0.5};
    for (int i = 0; i < (int)(sizeof(scales) / sizeof(scales[0])); i++) {
        NSUInteger w = ((NSUInteger)(pw * scales[i])) & ~(NSUInteger)7;
        NSUInteger h = ((NSUInteger)(ph * scales[i])) & ~(NSUInteger)1;
        if (w < 640 || h < 360) continue;
        NSString *key = [NSString stringWithFormat:@"%lux%lu", (unsigned long)w, (unsigned long)h];
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        [modes addObject:[[modeCls alloc] initWithWidth:w height:h refreshRate:rate]];
    }
    id settings = [[setCls alloc] init];
    [settings setHiDPI:hiDPI ? 1 : 0];
    [settings setModes:modes];
    if (![display applySettings:settings]) return nil;
    _display = display;
    return self;
}

- (CGDirectDisplayID)displayID {
    return [_display displayID];
}

@end
