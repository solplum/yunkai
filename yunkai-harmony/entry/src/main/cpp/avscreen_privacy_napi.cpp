#include "napi/native_api.h"
#include <multimedia/player_framework/native_avscreen_capture.h>
#include <multimedia/player_framework/native_avscreen_capture_base.h>
#include <multimedia/player_framework/native_avscreen_capture_errors.h>
#include <hilog/log.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <string>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD002026
#define LOG_TAG "YunkaiScreenPrivacy"

namespace {

struct PrivacyEventPayload {
    uint64_t sessionId = 0;
    uint64_t generation = 0;
    std::string type;
    int32_t code = 0;
    bool systemWindowProtection = false;
    bool sensitiveAppProtection = false;
    bool payloadValid = true;
    int64_t timestamp = 0;
};

// Lifecycle ops serialize on g_lifecycleMutex; callback dispatch only touches g_stateMutex.
std::mutex g_lifecycleMutex;
std::mutex g_stateMutex;
OH_AVScreenCapture *g_capture = nullptr;
napi_threadsafe_function g_tsfn = nullptr;
uint64_t g_sessionId = 0;
std::atomic<uint64_t> g_authGeneration{ 1 };
bool g_running = false;
bool g_cleanupHooked = false;

void SetStringProp(napi_env env, napi_value obj, const char *key, const std::string &val) {
    napi_value v = nullptr;
    napi_create_string_utf8(env, val.c_str(), val.size(), &v);
    if (v != nullptr) {
        napi_set_named_property(env, obj, key, v);
    }
}

void SetInt32Prop(napi_env env, napi_value obj, const char *key, int32_t val) {
    napi_value v = nullptr;
    napi_create_int32(env, val, &v);
    if (v != nullptr) {
        napi_set_named_property(env, obj, key, v);
    }
}

void SetInt64Prop(napi_env env, napi_value obj, const char *key, int64_t val) {
    napi_value v = nullptr;
    napi_create_int64(env, val, &v);
    if (v != nullptr) {
        napi_set_named_property(env, obj, key, v);
    }
}

void SetBoolProp(napi_env env, napi_value obj, const char *key, bool val) {
    napi_value v = nullptr;
    napi_get_boolean(env, val, &v);
    if (v != nullptr) {
        napi_set_named_property(env, obj, key, v);
    }
}

int64_t NowMillis() {
    const auto now = std::chrono::system_clock::now();
    return std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count();
}

void CallJsEventCallback(napi_env env, napi_value jsCb, void *context, void *data) {
    (void)context;
    auto *payload = static_cast<PrivacyEventPayload *>(data);
    if (payload == nullptr) {
        return;
    }
    if (env == nullptr || jsCb == nullptr) {
        delete payload;
        return;
    }

    napi_value eventObj = nullptr;
    if (napi_create_object(env, &eventObj) == napi_ok && eventObj != nullptr) {
        SetInt64Prop(env, eventObj, "sessionId", static_cast<int64_t>(payload->sessionId));
        SetInt64Prop(env, eventObj, "generation", static_cast<int64_t>(payload->generation));
        SetStringProp(env, eventObj, "type", payload->type);
        SetInt32Prop(env, eventObj, "code", payload->code);
        SetBoolProp(env, eventObj, "systemWindowProtection", payload->systemWindowProtection);
        SetBoolProp(env, eventObj, "sensitiveAppProtection", payload->sensitiveAppProtection);
        SetBoolProp(env, eventObj, "payloadValid", payload->payloadValid);
        SetInt64Prop(env, eventObj, "timestamp", payload->timestamp);

        napi_value undefined = nullptr;
        napi_get_undefined(env, &undefined);
        napi_value argv[1] = { eventObj };
        napi_value result = nullptr;
        napi_call_function(env, undefined, jsCb, 1, argv, &result);
    }
    delete payload;
}

uint64_t BumpAuthGeneration() {
    return g_authGeneration.fetch_add(1, std::memory_order_acq_rel) + 1;
}

void DispatchEvent(uint64_t sessionId, PrivacyEventPayload *payload) {
    if (payload == nullptr) {
        return;
    }
    if (payload->timestamp <= 0) {
        payload->timestamp = NowMillis();
    }
    std::lock_guard<std::mutex> lock(g_stateMutex);
    if (!g_running || sessionId != g_sessionId || g_tsfn == nullptr) {
        delete payload;
        return;
    }
    payload->sessionId = sessionId;
    payload->generation = g_authGeneration.load(std::memory_order_acquire);
    napi_status st = napi_call_threadsafe_function(g_tsfn, payload, napi_tsfn_nonblocking);
    if (st != napi_ok) {
        // Bump generation even if TSFN queue overflowed so egress checks fail closed.
        BumpAuthGeneration();
        delete payload;
    }
}

uint64_t ExtractSessionId(void *userData) {
    return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(userData));
}

void OnStateChange(struct OH_AVScreenCapture *capture, OH_AVScreenCaptureStateCode stateCode, void *userData) {
    (void)capture;
    uint64_t sid = ExtractSessionId(userData);
    auto *ev = new PrivacyEventPayload();
    ev->code = static_cast<int32_t>(stateCode);
    switch (stateCode) {
        case OH_SCREEN_CAPTURE_STATE_STARTED:
            BumpAuthGeneration();
            ev->type = "STARTED";
            break;
        case OH_SCREEN_CAPTURE_STATE_CANCELED:
            BumpAuthGeneration();
            ev->type = "CANCELED";
            break;
        case OH_SCREEN_CAPTURE_STATE_ENTER_PRIVATE_SCENE:
            BumpAuthGeneration();
            ev->type = "ENTER_PRIVATE_SCENE";
            break;
        case OH_SCREEN_CAPTURE_STATE_EXIT_PRIVATE_SCENE:
            BumpAuthGeneration();
            ev->type = "EXIT_PRIVATE_SCENE";
            break;
        case OH_SCREEN_CAPTURE_STATE_PAUSED_BY_USER:
        case OH_SCREEN_CAPTURE_STATE_PAUSED_BY_APP:
            BumpAuthGeneration();
            ev->type = "PAUSED";
            break;
        case OH_SCREEN_CAPTURE_STATE_RESUMED_BY_USER:
        case OH_SCREEN_CAPTURE_STATE_RESUMED_BY_APP:
            BumpAuthGeneration();
            ev->type = "RESUMED";
            break;
        case OH_SCREEN_CAPTURE_STATE_STOPPED_BY_USER:
        case OH_SCREEN_CAPTURE_STATE_INTERRUPTED_BY_OTHER:
        case OH_SCREEN_CAPTURE_STATE_STOPPED_BY_CALL:
        case OH_SCREEN_CAPTURE_STATE_STOPPED_BY_USER_SWITCHES:
            BumpAuthGeneration();
            ev->type = "STOPPED";
            break;
        default:
            ev->type = "STATE_CHANGE";
            break;
    }
    DispatchEvent(sid, ev);
}

void OnPrivacyProtect(OH_AVScreenCapture *capture, OH_PrivacyProtectInfo *privacyProtect, void *userData) {
    (void)capture;
    uint64_t sid = ExtractSessionId(userData);
    BumpAuthGeneration();
    auto *ev = new PrivacyEventPayload();
    ev->type = "PRIVACY_PROTECT";
    if (privacyProtect != nullptr) {
        ev->payloadValid = true;
        ev->systemWindowProtection = privacyProtect->systemWindowProtection;
        ev->sensitiveAppProtection = privacyProtect->sensitiveAppProtection;
    } else {
        ev->payloadValid = false;
        ev->systemWindowProtection = false;
        ev->sensitiveAppProtection = false;
    }
    DispatchEvent(sid, ev);
}

void OnCaptureContentChanged(OH_AVScreenCapture *capture, OH_AVScreenCaptureContentChangedEvent event,
                             OH_Rect *area, void *userData) {
    (void)capture;
    (void)area;
    uint64_t sid = ExtractSessionId(userData);
    auto *ev = new PrivacyEventPayload();
    ev->code = static_cast<int32_t>(event);
    switch (event) {
        case OH_SCREEN_CAPTURE_CONTENT_HIDE:
            BumpAuthGeneration();
            ev->type = "CONTENT_HIDE";
            break;
        case OH_SCREEN_CAPTURE_CONTENT_VISIBLE:
            BumpAuthGeneration();
            ev->type = "CONTENT_VISIBLE";
            break;
        case OH_SCREEN_CAPTURE_CONTENT_UNAVAILABLE:
            BumpAuthGeneration();
            ev->type = "CONTENT_UNAVAILABLE";
            break;
        default:
            ev->type = "CONTENT_CHANGED";
            break;
    }
    DispatchEvent(sid, ev);
}

void OnError(OH_AVScreenCapture *capture, int32_t errorCode, void *userData) {
    (void)capture;
    uint64_t sid = ExtractSessionId(userData);
    BumpAuthGeneration();
    auto *ev = new PrivacyEventPayload();
    ev->type = "ERROR";
    ev->code = errorCode;
    DispatchEvent(sid, ev);
}

void OnBufferAvailable(OH_AVScreenCapture *capture, OH_AVBuffer *buffer,
                       OH_AVScreenCaptureBufferType bufferType, int64_t timestamp, void *userData) {
    (void)capture;
    (void)buffer;
    (void)bufferType;
    (void)timestamp;
    (void)userData;
}

void ReleaseLocalCapture(OH_AVScreenCapture *capture, bool started) {
    if (capture == nullptr) {
        return;
    }
    if (started) {
        OH_AVScreenCapture_StopScreenCapture(capture);
    }
    OH_AVSCREEN_CAPTURE_ErrCode relRc = OH_AVScreenCapture_Release(capture);
    if (relRc != AV_SCREEN_CAPTURE_ERR_OK) {
        OH_LOG_WARN(LOG_APP, "AVScreenCapture_Release returned %{public}d", static_cast<int32_t>(relRc));
    }
}

// Caller must hold g_lifecycleMutex. If expectedSessionId > 0, only stops when matching.
int32_t StopSessionInternalLocked(uint64_t expectedSessionId) {
    OH_AVScreenCapture *captureToStop = nullptr;
    napi_threadsafe_function tsfnToRelease = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_stateMutex);
        if (expectedSessionId > 0 && expectedSessionId != g_sessionId) {
            return AV_SCREEN_CAPTURE_ERR_OK;
        }
        if (g_capture == nullptr && g_tsfn == nullptr && !g_running) {
            return AV_SCREEN_CAPTURE_ERR_OK;
        }
        g_running = false;
        ++g_sessionId;
        BumpAuthGeneration();
        captureToStop = g_capture;
        g_capture = nullptr;
        tsfnToRelease = g_tsfn;
        g_tsfn = nullptr;
    }

    int32_t rc = AV_SCREEN_CAPTURE_ERR_OK;
    if (captureToStop != nullptr) {
        rc = static_cast<int32_t>(OH_AVScreenCapture_StopScreenCapture(captureToStop));
        OH_AVSCREEN_CAPTURE_ErrCode relRc = OH_AVScreenCapture_Release(captureToStop);
        if (relRc != AV_SCREEN_CAPTURE_ERR_OK) {
            OH_LOG_WARN(LOG_APP, "AVScreenCapture_Release returned %{public}d", static_cast<int32_t>(relRc));
        }
    }
    if (tsfnToRelease != nullptr) {
        napi_release_threadsafe_function(tsfnToRelease, napi_tsfn_abort);
    }
    return rc;
}

void CleanupHook(void *arg) {
    (void)arg;
    std::lock_guard<std::mutex> lcLock(g_lifecycleMutex);
    StopSessionInternalLocked(0);
}

napi_value MakeStartResult(napi_env env, bool ok, int32_t errCode, int64_t sessionId,
                           int64_t generation, const std::string &detail) {
    napi_value obj = nullptr;
    napi_create_object(env, &obj);
    SetBoolProp(env, obj, "ok", ok);
    SetInt32Prop(env, obj, "errCode", errCode);
    SetInt64Prop(env, obj, "sessionId", sessionId);
    SetInt64Prop(env, obj, "generation", generation);
    SetStringProp(env, obj, "detail", detail);
    return obj;
}

napi_value GetCapabilities(napi_env env, napi_callback_info info) {
    (void)info;
    napi_value obj = nullptr;
    napi_create_object(env, &obj);
    SetInt32Prop(env, obj, "nativePrivacyApiLevel", 24);
    SetBoolProp(env, obj, "supportsPrivacyProtectCallback", true);
    SetBoolProp(env, obj, "supportsPrivacyMaskStrategy", true);
    SetBoolProp(env, obj, "supportsContentChangedCallback", true);
    return obj;
}

napi_value GetAuthGeneration(napi_env env, napi_callback_info info) {
    (void)info;
    napi_value v = nullptr;
    napi_create_int64(env, static_cast<int64_t>(g_authGeneration.load(std::memory_order_acquire)), &v);
    return v;
}

napi_value StartSession(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = { nullptr, nullptr, nullptr, nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 4) {
        return MakeStartResult(env, false, -1, 0, 0, "missing_arguments");
    }

    int32_t width = 720;
    int32_t height = 1280;
    int32_t privacyMaskMode = 0;
    napi_get_value_int32(env, args[0], &width);
    napi_get_value_int32(env, args[1], &height);
    napi_get_value_int32(env, args[2], &privacyMaskMode);

    if (width <= 0) { width = 720; }
    if (height <= 0) { height = 1280; }
    if (privacyMaskMode != 0 && privacyMaskMode != 1) { privacyMaskMode = 0; }

    napi_valuetype cbType = napi_undefined;
    napi_typeof(env, args[3], &cbType);
    if (cbType != napi_function) {
        return MakeStartResult(env, false, -1, 0, 0, "callback_not_function");
    }

    std::lock_guard<std::mutex> lcLock(g_lifecycleMutex);
    StopSessionInternalLocked(0);

    napi_value workName = nullptr;
    napi_create_string_utf8(env, "YunkaiPrivacyEvents", NAPI_AUTO_LENGTH, &workName);
    napi_threadsafe_function tsfn = nullptr;
    if (napi_create_threadsafe_function(env, args[3], nullptr, workName, 64, 1, nullptr, nullptr, nullptr,
                                        CallJsEventCallback, &tsfn) != napi_ok ||
        tsfn == nullptr) {
        return MakeStartResult(env, false, -2, 0, 0, "create_tsfn_failed");
    }

    OH_AVScreenCapture *capture = OH_AVScreenCapture_Create();
    if (capture == nullptr) {
        napi_release_threadsafe_function(tsfn, napi_tsfn_abort);
        return MakeStartResult(env, false, -3, 0, 0, "create_capture_failed");
    }

    OH_AVScreenCapture_CaptureStrategy *strategy = OH_AVScreenCapture_CreateCaptureStrategy();
    if (strategy == nullptr) {
        ReleaseLocalCapture(capture, false);
        napi_release_threadsafe_function(tsfn, napi_tsfn_abort);
        return MakeStartResult(env, false, -4, 0, 0, "create_strategy_failed");
    }

    OH_AVSCREEN_CAPTURE_ErrCode rc = OH_AVScreenCapture_StrategyForPrivacyMaskMode(strategy, privacyMaskMode);
    if (rc == AV_SCREEN_CAPTURE_ERR_OK) {
        rc = OH_AVScreenCapture_StrategyForPickerPopUp(strategy, true);
    }
    if (rc == AV_SCREEN_CAPTURE_ERR_OK) {
        rc = OH_AVScreenCapture_SetCaptureStrategy(capture, strategy);
    }
    OH_AVScreenCapture_ReleaseCaptureStrategy(strategy);
    if (rc != AV_SCREEN_CAPTURE_ERR_OK) {
        ReleaseLocalCapture(capture, false);
        napi_release_threadsafe_function(tsfn, napi_tsfn_abort);
        return MakeStartResult(env, false, static_cast<int32_t>(rc), 0, 0, "privacy_strategy_failed");
    }

    uint64_t candidateSid = 0;
    uint64_t startGen = 0;
    {
        std::lock_guard<std::mutex> lock(g_stateMutex);
        candidateSid = ++g_sessionId;
        startGen = BumpAuthGeneration();
        g_tsfn = tsfn;
        g_running = true;
    }
    void *userData = reinterpret_cast<void *>(static_cast<uintptr_t>(candidateSid));

    const struct StepCheck {
        const char *name;
        OH_AVSCREEN_CAPTURE_ErrCode code;
    } setupSteps[] = {
        { "set_state_callback_failed", OH_AVScreenCapture_SetStateCallback(capture, OnStateChange, userData) },
        { "set_error_callback_failed", OH_AVScreenCapture_SetErrorCallback(capture, OnError, userData) },
        { "set_data_callback_failed", OH_AVScreenCapture_SetDataCallback(capture, OnBufferAvailable, userData) },
        { "set_content_changed_callback_failed",
          OH_AVScreenCapture_SetCaptureContentChangedCallback(capture, OnCaptureContentChanged, userData) },
        { "set_privacy_protect_callback_failed",
          OH_AVScreenCapture_SetPrivacyProtectCallback(capture, OnPrivacyProtect, userData) },
        { "set_mic_disabled_failed", OH_AVScreenCapture_SetMicrophoneEnabled(capture, false) },
    };

    for (const auto &step : setupSteps) {
        if (step.code != AV_SCREEN_CAPTURE_ERR_OK) {
            {
                std::lock_guard<std::mutex> lock(g_stateMutex);
                g_running = false;
                g_tsfn = nullptr;
                ++g_sessionId;
                BumpAuthGeneration();
            }
            ReleaseLocalCapture(capture, false);
            napi_release_threadsafe_function(tsfn, napi_tsfn_abort);
            return MakeStartResult(env, false, static_cast<int32_t>(step.code), 0, 0, step.name);
        }
    }

    OH_AVScreenCaptureConfig config = {};
    config.captureMode = OH_CAPTURE_HOME_SCREEN;
    config.dataType = OH_ORIGINAL_STREAM;
    config.videoInfo.videoCapInfo.videoFrameWidth = width;
    config.videoInfo.videoCapInfo.videoFrameHeight = height;
    config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;

    OH_AVSCREEN_CAPTURE_ErrCode initErr = OH_AVScreenCapture_Init(capture, config);
    if (initErr != AV_SCREEN_CAPTURE_ERR_OK) {
        {
            std::lock_guard<std::mutex> lock(g_stateMutex);
            g_running = false;
            g_tsfn = nullptr;
            ++g_sessionId;
            BumpAuthGeneration();
        }
        ReleaseLocalCapture(capture, false);
        napi_release_threadsafe_function(tsfn, napi_tsfn_abort);
        return MakeStartResult(env, false, static_cast<int32_t>(initErr), 0, 0, "init_failed");
    }

    OH_AVSCREEN_CAPTURE_ErrCode startErr = OH_AVScreenCapture_StartScreenCapture(capture);
    if (startErr != AV_SCREEN_CAPTURE_ERR_OK) {
        {
            std::lock_guard<std::mutex> lock(g_stateMutex);
            g_running = false;
            g_tsfn = nullptr;
            ++g_sessionId;
            BumpAuthGeneration();
        }
        ReleaseLocalCapture(capture, false);
        napi_release_threadsafe_function(tsfn, napi_tsfn_abort);
        return MakeStartResult(env, false, static_cast<int32_t>(startErr), 0, 0, "start_failed");
    }

    {
        std::lock_guard<std::mutex> lock(g_stateMutex);
        g_capture = capture;
    }

    OH_LOG_INFO(LOG_APP, "AVScreenCapture privacy session started id=%{public}llu",
                static_cast<unsigned long long>(candidateSid));
    return MakeStartResult(env, true, 0, static_cast<int64_t>(candidateSid),
                           static_cast<int64_t>(startGen), "pending_consent");
}

napi_value StopSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t sidArg = 0;
    if (argc >= 1 && args[0] != nullptr) {
        napi_valuetype t = napi_undefined;
        napi_typeof(env, args[0], &t);
        if (t == napi_number) {
            napi_get_value_int64(env, args[0], &sidArg);
        }
    }
    uint64_t expectedSid = sidArg > 0 ? static_cast<uint64_t>(sidArg) : 0;

    std::lock_guard<std::mutex> lcLock(g_lifecycleMutex);
    int32_t rc = StopSessionInternalLocked(expectedSid);
    napi_value obj = nullptr;
    napi_create_object(env, &obj);
    SetBoolProp(env, obj, "ok", rc == AV_SCREEN_CAPTURE_ERR_OK);
    SetInt32Prop(env, obj, "errCode", rc);
    return obj;
}

napi_value Init(napi_env env, napi_value exports) {
    {
        std::lock_guard<std::mutex> lcLock(g_lifecycleMutex);
        if (!g_cleanupHooked) {
            napi_add_env_cleanup_hook(env, CleanupHook, nullptr);
            g_cleanupHooked = true;
        }
    }
    napi_property_descriptor desc[] = {
        { "getCapabilities", nullptr, GetCapabilities, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "getAuthGeneration", nullptr, GetAuthGeneration, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "startSession", nullptr, StartSession, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "stopSession", nullptr, StopSession, nullptr, nullptr, nullptr, napi_default, nullptr },
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

} // namespace

static napi_module demoModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "yunkai_screen_privacy",
    .nm_priv = nullptr,
    .reserved = { 0 },
};

extern "C" __attribute__((constructor)) void RegisterYunkaiScreenPrivacyModule(void) {
    napi_module_register(&demoModule);
}
