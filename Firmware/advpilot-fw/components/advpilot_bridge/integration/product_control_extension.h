// Included by the SDK's main/noise_control.cpp after its own headers (docs/product-integration.md).
#pragma once

#include "advp.h"

static void advp_register_commands(cJSON *commands);
static bool advp_invoke(const char *command, cJSON *params, noise_ctrl_session_generation_t generation,
                        const char *request_id);

#define PRODUCT_CONTROL_REGISTER_COMMANDS advp_register_commands
#define PRODUCT_CONTROL_INVOKE advp_invoke
