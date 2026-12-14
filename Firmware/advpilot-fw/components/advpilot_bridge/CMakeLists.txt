set(ADVP_SRCS "advp_plan.c" "advp_jobs.c" "advp_ble.c" "advp_cmd.c" "advp_camera.c")
set(ADVP_REQUIRES bt main muse esp_timer nvs_flash mbedtls)

if(IDF_TARGET STREQUAL "esp32s3")
    list(APPEND ADVP_REQUIRES espressif__esp_new_jpeg)
endif()

idf_component_register(
    SRCS ${ADVP_SRCS}
    INCLUDE_DIRS "include" "integration"
    PRIV_REQUIRES ${ADVP_REQUIRES}
    # Nothing references this component by symbol at boot: its constructor adds the GATT services.
    WHOLE_ARCHIVE)

if(CONFIG_ADVPILOT_STACKCHAN_CAMERA)
    target_link_libraries(${COMPONENT_LIB} PRIVATE idf::espressif__esp_video idf::espressif__m5stack_core_s3)
endif()
