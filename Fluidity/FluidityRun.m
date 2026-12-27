#import "bridging_header.h"
#import "remotecall/duo_milestone.h"
#import "remotecall/duo_worker_io.h"
#import "krw.h"

static void FluidityLog(NSString *line)
{
    NSLog(@"[Fluidity] %@", line);
    static NSFileHandle *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSHomeDirectory()
            stringByAppendingPathComponent:@"Documents/Fluidity.log"];
        [NSFileManager.defaultManager createFileAtPath:path
                                              contents:nil
                                            attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
    });

    NSData *data = [[line stringByAppendingString:@"\n"]
        dataUsingEncoding:NSUTF8StringEncoding];
    @try {
        [handle writeData:data];
    } @catch (__unused NSException *exception) {
    }
}

static void ReportRemoteCallStage(void (^report)(FluidityPhase),
                                  NSInteger stage)
{
    switch (stage) {
        case 0: report(FluidityPhaseFind); break;
        case 1: report(FluidityPhaseRemoteCall); break;
        case 2: report(FluidityPhaseRemoteCall2); break;
        case 3: report(FluidityPhaseRemoteCall3); break;
        default: break;
    }
}

BOOL FluidityIsSupportedDevice(void)
{
    return krw_duo_remotecall_milestone_is_supported() != NO;
}

static BOOL RunAnimationSpeed(BOOL enabled, double openSpeed,
                              double closeSpeed, BOOL syncHome,
                              void (^report)(FluidityPhase))
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = attached && krw_duo_apply_animation_speed(
        enabled, openSpeed, closeSpeed, syncHome, ^(NSInteger stage) {
            ReportRemoteCallStage(report, stage);
        }, ^(NSString *line) {
            FluidityLog(line);
        }, &error);

    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        FluidityLog([NSString stringWithFormat:
            @"animation speed failed: %@",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

void FluidityApplyAnimationSpeed(BOOL enabled, double openSpeed,
                                 double closeSpeed, BOOL syncHome,
                                 void (^phase)(FluidityPhase))
{
    void (^report)(FluidityPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!FluidityIsSupportedDevice()) {
            FluidityLog(@"unsupported device or build");
            report(FluidityPhaseFailed);
            return;
        }

        FluidityLog([NSString stringWithFormat:
            @"requested enabled=%d open=%.2f close=%.2f sync_home=%d",
            enabled ? 1 : 0, openSpeed, closeSpeed, syncHome ? 1 : 0]);
        report(FluidityPhaseKASLR);
        int status = krw_init(^(NSString *line) {
            FluidityLog(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                report(FluidityPhaseExploit);
            }
        });
        if (status != KRWStatusOK) {
            FluidityLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            report(FluidityPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        FluidityLog([NSString stringWithFormat:
            @"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        BOOL passed = RunAnimationSpeed(enabled, openSpeed, closeSpeed,
                                        syncHome, report);
        report(passed ? FluidityPhaseDone : FluidityPhaseFailed);
    });
}

BOOL SpringBoardDumperIsSupportedDevice(void)
{
    return krw_duo_remotecall_milestone_is_supported() != NO;
}

void SpringBoardDumperRun(void (^logLine)(NSString *line),
                          void (^phase)(NSInteger phase))
{
    void (^log)(NSString *) = [logLine copy];
    void (^report)(NSInteger) = [phase copy];
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (!SpringBoardDumperIsSupportedDevice()) {
            if (log) log(@"unsupported device or build");
            if (report) report(6);
            return;
        }
        if (log) log(@"[Dumper] initializing Terminus KRW…");
        if (report) report(1);
        int status = krw_init(^(NSString *line) {
            if (log) log(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                if (report) report(2);
            }
        });
        if (status != KRWStatusOK) {
            NSString *detail = krw_last_error() ?: @"unknown error";
            if (log) log([NSString stringWithFormat:
                @"[Dumper] krw_init failed: %@", detail]);
            if (report) report(6);
            return;
        }
        KRWInfo info = krw_info();
        if (log) log([NSString stringWithFormat:
            @"[Dumper] krw ready slide=%#llx base=%#llx capabilities=%#llx",
            info.kernelSlide, info.kernelBase, info.capabilities]);

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            RCDuoWorkerIOServer();
        });

        RCDuoWorkerIO io = {.fd = -1};
        NSError *error = nil;
        BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
        BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
        BOOL passed = NO;
        if (attached) {
            if (report) report(4);
            passed = krw_duo_dump_springboard_settings(
                ^(NSInteger stage) {
                    ReportRemoteCallStage(report, stage);
                }, ^(NSString *line) {
                    if (log) log(line);
                }, &error);
        } else if (!error) {
            error = [NSError errorWithDomain:@"SpringBoardDumper"
                                        code:1
                                    userInfo:@{NSLocalizedDescriptionKey:
                                        @"worker connection failed"}];
        }
        if (attached) krw_duo_detach_worker_io();
        if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
            RCDuoWorkerIOQuiesce(&io, NULL);
            RCDuoWorkerIOClose(&io);
        }
        if (passed) {
            if (log) log(@"[Dumper] PASS: SpringBoard settings dump completed.");
            if (report) report(5);
        } else {
            NSString *detail = error.localizedDescription ?: @"unknown error";
            if (log) log([NSString stringWithFormat:
                @"[Dumper] FAIL: %@", detail]);
            if (report) report(6);
        }
    });
}
