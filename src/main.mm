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

static std::atomic<bool> g_enabled{true};

// --- GTA V Native Hashes ---
constexpr uint64_t PLAYER_ID = 0x4F8644AF03D0E0D6;
constexpr uint64_t PLAYER_PED_ID = 0xD80958FC74E988A6;
constexpr uint64_t IS_PLAYER_FREE_AIMING = 0x2E397FD2ECD37C87;
constexpr uint64_t GET_GAMEPLAY_CAM_COORD = 0x14D6F5678D8F1B37;
constexpr uint64_t GET_GAMEPLAY_CAM_ROT = 0x837765A25378F0BB;
constexpr uint64_t SET_GAMEPLAY_CAM_RELATIVE_HEADING = 0x643ED62D5EA3BEBD;
constexpr uint64_t SET_GAMEPLAY_CAM_RELATIVE_PITCH = 0x6E5F2E6B1C1A21F5;
constexpr uint64_t GET_ENTITY_HEALTH = 0xEEF059FAD016D209;
constexpr uint64_t GET_PED_NEARBY_PEDS = 0x23F09EAD7AA0E04C;
constexpr uint64_t GET_WORLD_POSITION_OF_ENTITY_BONE = 0x17C07FC640E86B4E;
constexpr uint64_t SET_PLAYER_TARGETING_MODE = 0x5F9D97F7C0D35F76;
constexpr uint64_t GET_SCREEN_COORD_FROM_WORLD_COORD = 0x34E82F05DF2974F5;
constexpr uint64_t DRAW_LINE = 0x6B7256074AE34680;

// --- GTA V Bone IDs ---
constexpr int BONE_HEAD = 0x796E;
constexpr int BONE_NECK = 0x9995;
constexpr int BONE_PELVIS = 0x2E28;
constexpr int BONE_L_SHOULDER = 0xE39;
constexpr int BONE_R_SHOULDER = 0x62B;
constexpr int BONE_L_HAND = 0x188;
constexpr int BONE_R_HAND = 0x2A2;
constexpr int BONE_L_FOOT = 0x3F4;
constexpr int BONE_R_FOOT = 0x7D4;

static inline uint64_t F2U(float f) {
    uint32_t i; memcpy(&i, &f, sizeof(float)); return (uint64_t)i;
}

uint64_t call_native(uint64_t hash, std::initializer_list<uint64_t> args) {
    if (!p_nativeInit || !p_nativePush64 || !p_nativeCall) return 0;
    p_nativeInit(hash);
    for (auto arg : args) p_nativePush64(arg);
    return *p_nativeCall();
}

struct Vec3 { float x, y, z; };
static float get_dist(Vec3 a, Vec3 b) { return std::sqrt(std::pow(a.x - b.x, 2) + std::pow(a.y - b.y, 2) + std::pow(a.z - b.z, 2)); }

// Convert 3D world to 2D screen (returns false if behind camera)
static bool world_to_screen(Vec3 world, float* outX, float* outY) {
    if (!p_nativeCall) return false;
    return *(bool*)call_native(GET_SCREEN_COORD_FROM_WORLD_COORD, {F2U(world.x), F2U(world.y), F2U(world.z), (uint64_t)outX, (uint64_t)outY});
}

static void (*orig_presentDrawable)(id, SEL, id<CAMetalDrawable>) = nullptr;
static void hook_presentDrawable(id self, SEL _cmd, id<CAMetalDrawable> d) {
    if (g_enabled.load() && p_nativeCall) {
        uint64_t playerId = call_native(PLAYER_ID, {});
        uint64_t myPed = call_native(PLAYER_PED_ID, {});
        uint64_t nearbyPeds[16] = {0};
        call_native(GET_PED_NEARBY_PEDS, {myPed, (uint64_t)nearbyPeds, (uint64_t)-1});
        
        // --- 1. NATIVE AIM ASSIST ---
        call_native(SET_PLAYER_TARGETING_MODE, {3});
        
        // --- 2. MATH AIMBOT ---
        uint64_t bestTarget = 0;
        float bestDist = 9999.0f;
        Vec3 bestBone = {0,0,0};
        
        if (call_native(IS_PLAYER_FREE_AIMING, {playerId})) {
            float* camCoord = (float*)call_native(GET_GAMEPLAY_CAM_COORD, {});
            float* camRot = (float*)call_native(GET_GAMEPLAY_CAM_ROT, {2});
            
            if (camCoord && camRot) {
                for (int i = 0; i < 16; i++) {
                    uint64_t ped = nearbyPeds[i];
                    if (!ped || ped == myPed || call_native(GET_ENTITY_HEALTH, {ped}) <= 0) continue;
                    Vec3 bone = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_HEAD});
                    float dist = get_dist({camCoord[0], camCoord[1], camCoord[2]}, bone);
                    if (dist < bestDist) { bestDist = dist; bestTarget = ped; bestBone = bone; }
                }
                
                if (bestTarget && bestDist < 150.0f) {
                    Vec3 camPos = {camCoord[0], camCoord[1], camCoord[2]};
                    Vec3 dir = {bestBone.x - camPos.x, bestBone.y - camPos.y, bestBone.z - camPos.z};
                    float tYaw = std::atan2(dir.y, dir.x) * (180.0f / M_PI);
                    float tPitch = -std::atan2(dir.z, std::sqrt(dir.x*dir.x + dir.y*dir.y)) * (180.0f / M_PI);
                    
                    float smooth = 0.2f;
                    call_native(SET_GAMEPLAY_CAM_RELATIVE_HEADING, { F2U(camRot[2] + (tYaw - camRot[2]) * smooth) });
                    call_native(SET_GAMEPLAY_CAM_RELATIVE_PITCH, { F2U(camRot[0] + (tPitch - camRot[0]) * smooth) });
                }
            }
        }

        // --- 3. BONE ESP (WALLHACK) ---
        for (int i = 0; i < 16; i++) {
            uint64_t ped = nearbyPeds[i];
            if (!ped || ped == myPed || call_native(GET_ENTITY_HEALTH, {ped}) <= 0) continue;
            
            // Get bone positions
            Vec3 head = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_HEAD});
            Vec3 neck = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_NECK});
            Vec3 pelvis = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_PELVIS});
            Vec3 lShoulder = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_L_SHOULDER});
            Vec3 rShoulder = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_R_SHOULDER});
            Vec3 lHand = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_L_HAND});
            Vec3 rHand = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_R_HAND});
            Vec3 lFoot = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_L_FOOT});
            Vec3 rFoot = *(Vec3*)call_native(GET_WORLD_POSITION_OF_ENTITY_BONE, {ped, BONE_R_FOOT});
            
            float sHead[2], sNeck[2], sPelvis[2], sLSho[2], sRSho[2], sLHand[2], sRHand[2], sLFoot[2], sRFoot[2];
            
            if (world_to_screen(head, &sHead[0], &sHead[1]) &&
                world_to_screen(neck, &sNeck[0], &sNeck[1]) &&
                world_to_screen(pelvis, &sPelvis[0], &sPelvis[1]) &&
                world_to_screen(lShoulder, &sLSho[0], &sLSho[1]) &&
                world_to_screen(rShoulder, &sRSho[0], &sRSho[1]) &&
                world_to_screen(lHand, &sLHand[0], &sLHand[1]) &&
                world_to_screen(rHand, &sRHand[0], &sRHand[1]) &&
                world_to_screen(lFoot, &sLFoot[0], &sLFoot[1]) &&
                world_to_screen(rFoot, &sRFoot[0], &sRFoot[1])) {
                
                // Color: Red for enemies, Green for closest target
                int r = (ped == bestTarget) ? 0 : 255;
                int g = (ped == bestTarget) ? 255 : 0;
                int b = 0;
                int a = 200;
                
                // Draw skeleton lines using DRAW_LINE (takes 2D screen coords for UI)
                // Note: DRAW_LINE in GTA UI expects screen coords for 2D. 
                // Since we are drawing in the game loop, we can use DRAW_LINE with world coords, 
                // but for screen UI, we draw a 2D line. For now, we'll use the 3D points directly.
                
                // Connect Head -> Neck -> Pelvis
                call_native(DRAW_LINE, {F2U(head.x), F2U(head.y), F2U(head.z), F2U(neck.x), F2U(neck.y), F2U(neck.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                call_native(DRAW_LINE, {F2U(neck.x), F2U(neck.y), F2U(neck.z), F2U(pelvis.x), F2U(pelvis.y), F2U(pelvis.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                
                // Shoulders
                call_native(DRAW_LINE, {F2U(lShoulder.x), F2U(lShoulder.y), F2U(lShoulder.z), F2U(rShoulder.x), F2U(rShoulder.y), F2U(rShoulder.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                call_native(DRAW_LINE, {F2U(neck.x), F2U(neck.y), F2U(neck.z), F2U(lShoulder.x), F2U(lShoulder.y), F2U(lShoulder.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                call_native(DRAW_LINE, {F2U(neck.x), F2U(neck.y), F2U(neck.z), F2U(rShoulder.x), F2U(rShoulder.y), F2U(rShoulder.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                
                // Arms
                call_native(DRAW_LINE, {F2U(lShoulder.x), F2U(lShoulder.y), F2U(lShoulder.z), F2U(lHand.x), F2U(lHand.y), F2U(lHand.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                call_native(DRAW_LINE, {F2U(rShoulder.x), F2U(rShoulder.y), F2U(rShoulder.z), F2U(rHand.x), F2U(rHand.y), F2U(rHand.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                
                // Legs
                call_native(DRAW_LINE, {F2U(pelvis.x), F2U(pelvis.y), F2U(pelvis.z), F2U(lFoot.x), F2U(lFoot.y), F2U(lFoot.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
                call_native(DRAW_LINE, {F2U(pelvis.x), F2U(pelvis.y), F2U(pelvis.z), F2U(rFoot.x), F2U(rFoot.y), F2U(rFoot.z), (uint64_t)r, (uint64_t)g, (uint64_t)b, (uint64_t)a});
            }
        }
    }
    if (orig_presentDrawable) orig_presentDrawable(self, _cmd, d);
}

// --- Toggle Logic ---
static UILabel* g_statusLabel = nil;
static id g_toggleTarget = nil;

@interface CrookToggleTarget : NSObject
- (void)toggle;
@end

@implementation CrookToggleTarget
- (void)toggle {
    g_enabled = !g_enabled;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_enabled) {
            g_statusLabel.text = @" CROOK: ON ";
            g_statusLabel.textColor = [UIColor greenColor];
        } else {
            g_statusLabel.text = @" CROOK: OFF ";
            g_statusLabel.textColor = [UIColor redColor];
        }
        g_statusLabel.hidden = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            g_statusLabel.hidden = YES;
        });
    });
}
@end

static UIWindow* get_best_window() {
    return [UIApplication sharedApplication].windows.firstObject;
}

__attribute__((constructor))
static void bootstrap(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        void* handle = dlopen("@executable_path/Frameworks/ScriptHookV.dylib", RTLD_LAZY);
        if (handle) {
            p_nativeInit = (NativeInit_t)dlsym(handle, "_Z10nativeInitm");
            if (!p_nativeInit) p_nativeInit = (NativeInit_t)dlsym(handle, "nativeInit");
            p_nativePush64 = (NativePush64_t)dlsym(handle, "nativePush64");
            p_nativeCall = (NativeCall_t)dlsym(handle, "nativeCall");
            
            UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"CrookPaidAim" message:@"ESP & Aimbot Injected!" preferredStyle:UIAlertControllerStyleAlert];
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
        
        g_statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 60, 100, 30)];
        g_statusLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
        g_statusLabel.textColor = [UIColor greenColor];
        g_statusLabel.font = [UIFont boldSystemFontOfSize:14];
        g_statusLabel.text = @" CROOK: ON ";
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
