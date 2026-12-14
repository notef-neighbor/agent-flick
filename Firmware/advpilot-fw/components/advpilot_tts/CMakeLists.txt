# Muse's text replies spoken on the gadget with sanoTTS-jp (fetch-sanotts.sh puts it in third_party/).
# Built only with CONFIG_ADVPILOT_LOCAL_TTS; without it the chat session keeps its silent captions.
# The requirements are the same either way: the build reads them before the configuration is known.
set(SANOTTS "${CMAKE_CURRENT_LIST_DIR}/../../third_party/sanoTTS-jp")
set(reqs muse esp_partition esp_mm esp_timer spi_flash)
if(EXISTS "${SANOTTS}/esp32/main/saan_kanji.c")
    list(APPEND reqs saanotts_core)
endif()

set(srcs "")
set(frags "")
if(CONFIG_ADVPILOT_LOCAL_TTS)
    if(NOT EXISTS "${SANOTTS}/esp32/main/saan_kanji.c")
        message(FATAL_ERROR "sanoTTS-jp is missing: run fetch-sanotts.sh (or turn CONFIG_ADVPILOT_LOCAL_TTS off)")
    endif()
    set(srcs "advp_tts.c" "advp_voice_dsp.c" "${SANOTTS}/esp32/main/saan_kanji.c" "${SANOTTS}/esp32/main/saan_dict.c")
    set(frags "linker.lf")
endif()

idf_component_register(
    SRCS ${srcs}
    PRIV_INCLUDE_DIRS "${SANOTTS}/esp32/main"
    PRIV_REQUIRES ${reqs}
    LDFRAGMENTS ${frags}
    # The chat session calls it through weak symbols, which would not pull it in.
    WHOLE_ARCHIVE)
if(CONFIG_ADVPILOT_LOCAL_TTS)
    target_compile_definitions(${COMPONENT_LIB} PRIVATE SAAN_KANJI=1 CHARSET_UTF_8)
endif()
