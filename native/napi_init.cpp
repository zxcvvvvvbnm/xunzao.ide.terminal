/**
 * 循造终端 — NAPI 入口（仅终端后端，不含 VM/QEMU/HiSH）
 * Open source: https://gitee.com/mencaje/xunzao.ide.terminal
 */
#include "napi/native_api.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "xunzao_term_core.h"
#include "xunzao_term_spawn.h"
#include "xunzao_archive.h"
#include "xunzao_runtime.h"
#include "xunzao_elf_inspect.h"

static std::string getString(napi_env env, napi_value value) {
    size_t len = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &len);
    std::string out(len, '\0');
    if (len > 0) {
        napi_get_value_string_utf8(env, value, &out[0], len + 1, &len);
        out.resize(len);
    }
    return out;
}

static napi_value TermCoreVersion(napi_env env, napi_callback_info info) {
    (void)info;
    napi_value result;
    napi_create_string_utf8(env, xunzao_term_core_version(), NAPI_AUTO_LENGTH, &result);
    return result;
}

static napi_value TermCoreComplete(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string prefix = "";
    if (argc >= 1) {
        prefix = getString(env, args[0]);
    }
    char buf[512];
    int kind = xunzao_term_complete(prefix.c_str(), buf, sizeof(buf));
    napi_value obj;
    napi_create_object(env, &obj);
    napi_value vKind;
    napi_create_int32(env, kind, &vKind);
    napi_value vText;
    napi_create_string_utf8(env, buf, NAPI_AUTO_LENGTH, &vText);
    napi_set_named_property(env, obj, "kind", vKind);
    napi_set_named_property(env, obj, "text", vText);
    return obj;
}

static napi_value TermCoreTokenize(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string line = "";
    if (argc >= 1) {
        line = getString(env, args[0]);
    }
    char buf[2048];
    int n = xunzao_term_tokenize(line.c_str(), buf, sizeof(buf));
    napi_value obj;
    napi_create_object(env, &obj);
    napi_value vCount;
    napi_create_int32(env, n, &vCount);
    napi_value vJson;
    napi_create_string_utf8(env, n >= 0 ? buf : "[]", NAPI_AUTO_LENGTH, &vJson);
    napi_set_named_property(env, obj, "count", vCount);
    napi_set_named_property(env, obj, "json", vJson);
    return obj;
}

static napi_value TermCoreEcho(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::vector<std::string> parts;
    std::vector<const char *> ptrs;
    if (argc >= 1) {
        bool isArray = false;
        napi_is_array(env, args[0], &isArray);
        if (isArray) {
            uint32_t len = 0;
            napi_get_array_length(env, args[0], &len);
            for (uint32_t i = 0; i < len; ++i) {
                napi_value item;
                napi_get_element(env, args[0], i, &item);
                parts.push_back(getString(env, item));
            }
        }
    }
    ptrs.reserve(parts.size());
    for (size_t i = 0; i < parts.size(); ++i) {
        ptrs.push_back(parts[i].c_str());
    }
    char buf[2048];
    int omit = 0;
    int rc = xunzao_term_echo((int)ptrs.size(), ptrs.empty() ? nullptr : ptrs.data(),
                              buf, sizeof(buf), &omit);
    napi_value obj;
    napi_create_object(env, &obj);
    napi_value vOk;
    napi_get_boolean(env, rc == 0, &vOk);
    napi_value vText;
    napi_create_string_utf8(env, rc == 0 ? buf : "", NAPI_AUTO_LENGTH, &vText);
    napi_value vOmit;
    napi_get_boolean(env, omit != 0, &vOmit);
    napi_set_named_property(env, obj, "ok", vOk);
    napi_set_named_property(env, obj, "text", vText);
    napi_set_named_property(env, obj, "omitNewline", vOmit);
    return obj;
}

static napi_value TermCoreSpawn(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path = "";
    if (argc >= 1) {
        path = getString(env, args[0]);
    }
    std::vector<std::string> parts;
    parts.push_back(path);
    if (argc >= 2) {
        bool isArray = false;
        napi_is_array(env, args[1], &isArray);
        if (isArray) {
            uint32_t len = 0;
            napi_get_array_length(env, args[1], &len);
            for (uint32_t i = 0; i < len; ++i) {
                napi_value item;
                napi_get_element(env, args[1], i, &item);
                parts.push_back(getString(env, item));
            }
        }
    }
    std::vector<std::string> envPairs;
    if (argc >= 3) {
        bool isArray = false;
        napi_is_array(env, args[2], &isArray);
        if (isArray) {
            uint32_t len = 0;
            napi_get_array_length(env, args[2], &len);
            for (uint32_t i = 0; i < len; ++i) {
                napi_value item;
                napi_get_element(env, args[2], i, &item);
                envPairs.push_back(getString(env, item));
            }
        }
    }
    std::vector<char *> argv;
    argv.reserve(parts.size() + 1);
    for (size_t i = 0; i < parts.size(); ++i) {
        argv.push_back(const_cast<char *>(parts[i].c_str()));
    }
    argv.push_back(nullptr);

    std::vector<const char *> envPtr;
    envPtr.reserve(envPairs.size());
    for (size_t i = 0; i < envPairs.size(); ++i) {
        envPtr.push_back(envPairs[i].c_str());
    }

    char outBuf[256 * 1024];
    char errBuf[64 * 1024];
    outBuf[0] = '\0';
    errBuf[0] = '\0';
    int code = 126;
    int rc = xunzao_term_spawn(path.c_str(), argv.data(),
                               envPtr.empty() ? nullptr : envPtr.data(),
                               (int)envPtr.size(),
                               outBuf, sizeof(outBuf),
                               errBuf, sizeof(errBuf),
                               &code);
    if (rc != 0 && errBuf[0] == '\0') {
        snprintf(errBuf, sizeof(errBuf), "启动失败\n");
    }

    napi_value obj;
    napi_create_object(env, &obj);
    napi_value vOut;
    napi_create_string_utf8(env, outBuf, NAPI_AUTO_LENGTH, &vOut);
    napi_value vErr;
    napi_create_string_utf8(env, errBuf, NAPI_AUTO_LENGTH, &vErr);
    napi_value vCode;
    napi_create_int32(env, code, &vCode);
    napi_set_named_property(env, obj, "stdout", vOut);
    napi_set_named_property(env, obj, "stderr", vErr);
    napi_set_named_property(env, obj, "exitCode", vCode);
    return obj;
}

static napi_value TermChmodExec(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path = "";
    if (argc >= 1) {
        path = getString(env, args[0]);
    }
    int rc = xunzao_chmod_exec(path.c_str());
    napi_value result;
    napi_get_boolean(env, rc == 0, &result);
    return result;
}

static napi_value TermCoreSpawnInterrupt(napi_env env, napi_callback_info info) {
    (void)info;
    int ok = xunzao_term_spawn_interrupt();
    napi_value result;
    napi_get_boolean(env, ok != 0, &result);
    return result;
}

static napi_value TermCoreSpawnIsRunning(napi_env env, napi_callback_info info) {
    (void)info;
    int ok = xunzao_term_spawn_is_running();
    napi_value result;
    napi_get_boolean(env, ok != 0, &result);
    return result;
}

static napi_value TermCoreExtract(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string archivePath = "";
    std::string destDir = "";
    if (argc >= 1) {
        archivePath = getString(env, args[0]);
    }
    if (argc >= 2) {
        destDir = getString(env, args[1]);
    }
    char err[512];
    err[0] = '\0';
    int rc = xunzao_archive_extract(archivePath.c_str(), destDir.c_str(), err, sizeof(err));
    napi_value obj;
    napi_create_object(env, &obj);
    napi_value vOk;
    napi_get_boolean(env, rc == 0, &vOk);
    napi_value vCode;
    napi_create_int32(env, rc, &vCode);
    napi_value vErr;
    napi_create_string_utf8(env, err, NAPI_AUTO_LENGTH, &vErr);
    napi_set_named_property(env, obj, "ok", vOk);
    napi_set_named_property(env, obj, "code", vCode);
    napi_set_named_property(env, obj, "error", vErr);
    return obj;
}

static napi_value TermRuntimeExec(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string kind = "";
    if (argc >= 1) {
        kind = getString(env, args[0]);
    }
    std::vector<std::string> storage;
    std::vector<const char *> argv;
    if (argc >= 2) {
        bool isArray = false;
        napi_is_array(env, args[1], &isArray);
        if (isArray) {
            uint32_t len = 0;
            napi_get_array_length(env, args[1], &len);
            for (uint32_t i = 0; i < len; i++) {
                napi_value item;
                napi_get_element(env, args[1], i, &item);
                storage.push_back(getString(env, item));
            }
        }
    }
    if (storage.empty()) {
        storage.push_back(kind);
    }
    for (size_t i = 0; i < storage.size(); i++) {
        argv.push_back(storage[i].c_str());
    }
    char outBuf[256 * 1024];
    char errBuf[64 * 1024];
    outBuf[0] = '\0';
    errBuf[0] = '\0';
    int code = xunzao_runtime_exec(kind.c_str(), (int)argv.size(), argv.data(), outBuf, sizeof(outBuf), errBuf,
                                   sizeof(errBuf));
    napi_value obj;
    napi_create_object(env, &obj);
    napi_value vOut;
    napi_create_string_utf8(env, outBuf, NAPI_AUTO_LENGTH, &vOut);
    napi_value vErr;
    napi_create_string_utf8(env, errBuf, NAPI_AUTO_LENGTH, &vErr);
    napi_value vCode;
    napi_create_int32(env, code, &vCode);
    napi_set_named_property(env, obj, "stdout", vOut);
    napi_set_named_property(env, obj, "stderr", vErr);
    napi_set_named_property(env, obj, "exitCode", vCode);
    return obj;
}

static napi_value TermElfInspect(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path = "";
    if (argc >= 1) {
        path = getString(env, args[0]);
    }
    char json[8192];
    char err[512];
    json[0] = '\0';
    err[0] = '\0';
    int rc = xunzao_elf_inspect(path.c_str(), json, sizeof(json), err, sizeof(err));
    napi_value obj;
    napi_create_object(env, &obj);
    napi_value vOk;
    napi_get_boolean(env, rc == 0, &vOk);
    napi_value vJson;
    napi_create_string_utf8(env, json, NAPI_AUTO_LENGTH, &vJson);
    napi_value vErr;
    napi_create_string_utf8(env, err, NAPI_AUTO_LENGTH, &vErr);
    napi_set_named_property(env, obj, "ok", vOk);
    napi_set_named_property(env, obj, "json", vJson);
    napi_set_named_property(env, obj, "error", vErr);
    return obj;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"termCoreVersion", nullptr, TermCoreVersion, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termCoreComplete", nullptr, TermCoreComplete, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termCoreTokenize", nullptr, TermCoreTokenize, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termCoreEcho", nullptr, TermCoreEcho, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termCoreSpawn", nullptr, TermCoreSpawn, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termCoreSpawnInterrupt", nullptr, TermCoreSpawnInterrupt, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termCoreSpawnIsRunning", nullptr, TermCoreSpawnIsRunning, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termChmodExec", nullptr, TermChmodExec, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termCoreExtract", nullptr, TermCoreExtract, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termRuntimeExec", nullptr, TermRuntimeExec, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"termElfInspect", nullptr, TermElfInspect, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module termModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "xunzaoterm",
    .nm_priv = ((void *)0),
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterXunzaoTermModule(void) {
    napi_module_register(&termModule);
}
