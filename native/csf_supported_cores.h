#pragma once
#include "csf_native_profiles.h"

// Exact hash selects both the address table and its byte signatures.
inline bool csf_supported_core(const char* sha256) {
    return csf_native_profile(sha256) != nullptr;
}
