cmake_minimum_required(VERSION 3.16)

# The Muse Gadget SDK's esp32 directory, at the commit this project was written against.
if(NOT DEFINED MUSE_SDK)
    set(MUSE_SDK "$ENV{MUSE_SDK}")
endif()
if(NOT EXISTS "${MUSE_SDK}/cmake/project.cmake")
    message(FATAL_ERROR "Set MUSE_SDK to muse-gadget-sdk/esp32")
endif()

# sanoTTS-jp (fetch-sanotts.sh), for CONFIG_ADVPILOT_LOCAL_TTS: its core component, with kanji reading on.
set(ADVP_SANOTTS_COMPONENTS "${CMAKE_CURRENT_LIST_DIR}/third_party/sanoTTS-jp/esp32/components")
if(EXISTS "${ADVP_SANOTTS_COMPONENTS}/saanotts_core/CMakeLists.txt")
    list(APPEND EXTRA_COMPONENT_DIRS "${ADVP_SANOTTS_COMPONENTS}")
    set(SAAN_KANJI 1 CACHE BOOL "sanoTTS-jp reads kanji on the gadget" FORCE)
endif()

set(PRODUCT_CONTROL_COMPONENT advpilot_bridge)
set(PRODUCT_CONTROL_EXTENSION_HEADER product_control_extension.h)
set(PRODUCT_CONTROL_EXTENSION_IMPL product_control_extension.inc)
include("${MUSE_SDK}/cmake/project.cmake")
project(advpilot-muse)
include("${MUSE_SDK}/cmake/validate_config.cmake")
include("${MUSE_SDK}/cmake/esp_lvgl_adapter_fix.cmake")
