#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <initializer_list>
#import <objc/runtime.h>
#include <cmath>
#include <atomic>
#include <dlfcn.h>

typedef void (*NativeInit_t)(uint64_t hash);
typedef void (*NativePush64_t)(uint64_t val);
typedef uint64_t* (*NativeCall_t)();

static NativeInit_t p_nativeInit = nullptr;
static NativePush64_t p_nativePush64 = nullptr;
static NativeCall_t p_nativeCall = nullptr;

static std::atomic<bool> g_aimbotEnabled{true};
static std::atomic<bool> g_laserEnabled{true};

// --- GTA V Native Hashes ---
constexpr uint64_t PLAYER_ID = 0x4F8644AF03D0E0D6;
constexpr uint64_t PLAYER_PED_ID = 0xD80958FC74E988A6;
constexpr uint64_t IS_PLAYER_FREE_AIMING = 0x2E397FD2ECD37C87;
constexpr uint64_t GET_GAMEPLAY_CAM_COORD = 0x14D6F5678D8F1B37;
constexpr uint64_t GET_GAMEPLAY_CAM_ROT = 0x837765A25378F0BB;
constexpr uint64_t SET_GAMEPLAY_CAM_RELATIVE_HEADING = 0x643ED62D5EA3BEBD;
constexpr uint64_t SET_GAMEPLAY_CAM_RELATIVE_PITCH = 0x6E5F2E6B1C1A21F5;
constexpr uint64_t GET_ENTITY_COORDS = 0x3FEF770D40960D5A;
constexpr uint64_t GET_WORLD_POSITION_OF_ENTITY_BONE = 0x17C07FC640E86B4E;
constexpr uint64_t GET_ENTITY_HEALTH = 0xEEF059FAD016D209;
constexpr uint64_t GET_PED_NEARBY_PEDS = 0x23F09EAD7AA0E04C;
constexpr uint64_t GET_ENTITY_FORWARD_VECTOR = 0x0DB7A63D35BA0440;
constexpr uint64_t DRAW_LINE = 0x6B7256074AE34680;

// Helper to convert float to uint64_t for ScriptHookV
static inline uint64_t F2U(float f) {
    uint32_t i;
    memcpy(&i, &f, sizeof(float));
    return (uint64_t)i;
}

uint64_t call_native(uint64_t hash, std::initializer_list<uint64_t> args) {
    if (!p_nativeInit || !p_nativePush64 || !p_nativeCall) return 0;
    p_nativeInit(hash);
    for (auto arg : args) p_nativePush64(arg);
    return *p_nativeCall();
}

struct Vec3 { float x, y, z; };

static float get_dist(Vec3 a, Vec3 b) {
    return std::sqrt(std::pow(a.x - b.x, 2) + std::pow(a.y - b.y, 2) + std::pow(a.z - b.z, 2));
}

static UIWindow* get_best_window() {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                    if (window.isKeyWindow) return window;
                }
            }
        }
    }
    return [UIApplication sharedApplication].windows.firstObject;
}

static void (*orig_presentDrawable)(id, SEL, id<CAMetalDrawable>) = nullptr;
static void hook_presentDrawable(id self, SEL _cmd, id<CAMetalDrawable> d) {
    if (p_nativeCall) {
        uint64_t playerId = call_native(PLAYER_ID, {});
        uint64_t aiming = call_native(IS_PLAYER_FREE_AIMING, {playerId});
        
        // --- AIMBOT LOGIC ---
        if (g_aimbotEnabled.load() && aiming) {
            float* camCoord = (float*)call_native(GET_GAMEPLAY_CAM_COORD, {});
            float* camRot = (float*)call_native(GET_GAMEPLAY_CAM_ROT, {2});
            
            if (camCoord && camRot) {
                uint64_t myPed = call_native(PLAYER_PED_ID, {});
                uint64_t nearbyPeds[16] = {0};
                call_native(GET_PED_NEARBY_PEDS, {myPed, (uint64_t)nearbyPeds, (uint64_t)-1});
                
                uint64_t bestTarget = 0;
                float bestDist = 9999.0f;
                Vec3 bestBonePos = {0,0,0};
                
                for (int i = 0; i < 16; i++) {
                    uint64_t ped = nearbyPeds[i];
                    if (!ped || ped == myPed) continue;
                    if (call_native(GET_ENTITY_HEALTH, {ped}) <= 0) continue;
                    
                    Vec3 bonePos = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, 0x796E});
                    float dist = get_dist({camCoord[0], camCoord[1], camCoord[2]}, bonePos);
                    
                    if (dist < bestDist) {
                        bestDist = dist;
                        bestTarget = ped;
                        bestBonePos = bonePos;
                    }
                }
                
                if (bestTarget && bestDist < 150.0f) {
                    Vec3 camPos = {camCoord[0], camCoord[1], camCoord[2]};
                    Vec3 dir = {bestBonePos.x - camPos.x, bestBonePos.y - camPos.y, bestBonePos.z - camPos.z};
                    
                    float targetYaw = std::atan2(dir.y, dir.x) * (180.0f / M_PI);
                    float targetPitch = -std::atan2(dir.z, std::sqrt(dir.x*dir.x + dir.y*dir.y)) * (180.0f / M_PI);
                    
                    float smooth = 0.2f;
                    float newYaw = camRot[2] + (targetYaw - camRot[2]) * smooth;
                    float newPitch = camRot[0] + (targetPitch - camRot[0]) * smooth;
                    
                    call_native(SET_GAMEPLAY_CAM_RELATIVE_HEADING, { F2U(newYaw) });
                    call_native(SET_GAMEPLAY_CAM_RELATIVE_PITCH, { F2U(newPitch) });
                }
            }
        }

        // --- REALISTIC BEAM SYSTEM LOGIC ---
        if (g_laserEnabled.load()) {
            uint64_t myPed = call_native(PLAYER_PED_ID, {});
            float* myPos = (float*)call_native(GET_ENTITY_COORDS, {myPed, 1});
            float* fwdVec = (float*)call_native(GET_ENTITY_FORWARD_VECTOR, {myPed});
            
            if (myPos && fwdVec) {
                Vec3 start = {myPos[0], myPos[1], myPos[2] + 0.6f};
                Vec3 end = {
                    start.x + (fwdVec[0] * 50.0f),
                    start.y + (fwdVec[1] * 50.0f),
                    start.z + (fwdVec[2] * 50.0f)
                };
                
                call_native(DRAW_LINE, {
                    F2U(start.x), F2U(start.y), F2U(start.z),
                    F2U(end.x), F2U(end.y), F2U(end.z),
                    255, 0, 0, 150
                });
            }
        }
    }
    if (orig_presentDrawable) orig_presentDrawable(self, _cmd, d);
}

// --- Popup & Toggle ---
static UILabel* g_statusLabel = nil;
static id g_toggleTarget = nil;

@interface CrookToggleTarget : NSObject
- (void)toggle;
@end

@implementation CrookToggleTarget
- (void)toggle {
    g_aimbotEnabled = !g_aimbotEnabled;
    g_laserEnabled = !g_laserEnabled;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_aimbotEnabled) {
            g_statusLabel.text = @" ON ";
            g_statusLabel.textColor = [UIColor greenColor];
        } else {
            g_statusLabel.text = @" OFF ";
            g_statusLabel.textColor = [UIColor redColor];
        }
        g_statusLabel.hidden = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            g_statusLabel.hidden = YES;
        });
    });
}
@end

__attribute__((constructor))
static void bootstrap(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        void* handle = dlopen("@executable_path/Frameworks/ScriptHookV.dylib", RTLD_LAZY);
        if (handle) {
            p_nativeInit = (NativeInit_t)dlsym(handle, "_Z10nativeInitm");
            if (!p_nativeInit) p_nativeInit = (NativeInit_t)dlsym(handle, "nativeInit");
            p_nativePush64 = (NativePush64_t)dlsym(handle, "nativePush64");
            p_nativeCall = (NativeCall_t)dlsym(handle, "nativeCall");
            
            UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"CrookPaidAim & Beam" message:@"Injected successfully! 3-finger tap to toggle." preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            UIWindow *alertWindow = get_best_window();
            if (alertWindow) {
                [alertWindow.rootViewController presentViewController:alert animated:YES completion:nil];
            }
        }

        Class cls = objc_getClass("CAMetalLayer");
        if (cls) {
            Method m = class_getInstanceMethod(cls, sel_registerName("presentDrawable:"));
            if (m) {
                IMP imp = method_getImplementation(m);
                IMP replaced = imp_implementationWithBlock(^(id _self, id<CAMetalDrawable> dr){
                    hook_presentDrawable(_self, @selector(presentDrawable:), dr);
                });
                orig_presentDrawable = (void(*)(id,SEL,id<CAMetalDrawable>))imp;
                method_setImplementation(m, replaced);
            }
        }
        
        g_statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 60, 80, 30)];
        g_statusLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
        g_statusLabel.textColor = [UIColor greenColor];
        g_statusLabel.font = [UIFont boldSystemFontOfSize:14];
        g_statusLabel.text = @" ON ";
        g_statusLabel.hidden = YES;
        g_statusLabel.layer.cornerRadius = 8;
        g_statusLabel.clipsToBounds = YES;
        g_statusLabel.textAlignment = NSTextAlignmentCenter;
        
        UIWindow *window = get_best_window();
        if (window) {
            [window addSubview:g_statusLabel];
            
            g_toggleTarget = [CrookToggleTarget new];
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:g_toggleTarget action:@selector(toggle)];
            tap.numberOfTouchesRequired = 3;
            [window addGestureRecognizer:tap];
        }
    });
}
