#include "advp.h"

#include "sdkconfig.h"

#if CONFIG_ADVPILOT_STACKCHAN_CAMERA

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#include "bsp/esp-bsp.h"
#include "bsp/m5stack_core_s3.h"
#include "cJSON.h"
#include "esp_heap_caps.h"
#include "esp_jpeg_enc.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "esp_video_device.h"
#include "esp_video_init.h"
#include "esp_video_ioctl.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "linux/videodev2.h"
#include "mbedtls/base64.h"

#include "noise_control.h"

static const char *TAG = "advp.cam";

#define CAM_BUFFERS      2
#define CAM_SETTLE_US    650000LL   /* allow GC0308 auto-exposure/AWB to settle */
#define CAM_LIMIT_US     3500000LL
#define CAM_QUALITY      72
#define CAM_MAX_B64_OUT  230000     /* stay comfortably under Muse's 256 KiB control limit */

typedef struct {
    uint64_t generation;
    char request_id[48];
} cam_req_t;

static StaticSemaphore_t s_cam_lock_storage;
static SemaphoreHandle_t s_cam_lock;

static void cam_lock(void)
{
    if (!s_cam_lock) s_cam_lock = xSemaphoreCreateMutexStatic(&s_cam_lock_storage);
    xSemaphoreTake(s_cam_lock, portMAX_DELAY);
}

static void cam_unlock(void) { xSemaphoreGive(s_cam_lock); }

static void close_dvp(int *fd_out)
{
    if (fd_out && *fd_out >= 0) {
        int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
        (void)ioctl(*fd_out, VIDIOC_STREAMOFF, &type);
        close(*fd_out);
        *fd_out = -1;
    }
    esp_err_t err = esp_video_deinit();
    for (int i = 0; err == ESP_ERR_INVALID_STATE && i < 20; i++) {
        vTaskDelay(pdMS_TO_TICKS(10));
        err = esp_video_deinit();
    }
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        ESP_LOGW(TAG, "esp_video_deinit: %s", esp_err_to_name(err));
    }
    (void)bsp_feature_enable(BSP_FEATURE_CAMERA, false);
}

static bool capture_jpeg_psram(uint8_t **jpeg_out, size_t *jpeg_len, int *width_out, int *height_out, const char **err_out)
{
    *jpeg_out = NULL;
    *jpeg_len = 0;
    if (width_out) *width_out = 0;
    if (height_out) *height_out = 0;
    *err_out = "camera capture failed";

    int fd = -1;
    void *maps[CAM_BUFFERS] = { NULL };
    size_t map_lens[CAM_BUFFERS] = { 0 };
    jpeg_enc_handle_t jenc = NULL;
    uint8_t *jbuf = NULL;
    bool ok = false;

    cam_lock();

    esp_err_t err = bsp_camera_start(NULL);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "bsp_camera_start failed: %s", esp_err_to_name(err));
        *err_out = "bsp_camera_start failed";
        goto cleanup;
    }

    fd = open(ESP_VIDEO_DVP_DEVICE_NAME, O_RDONLY);
    if (fd < 0) {
        ESP_LOGE(TAG, "open(%s) failed: errno=%d", ESP_VIDEO_DVP_DEVICE_NAME, errno);
        *err_out = "camera device unavailable";
        goto cleanup;
    }

    struct timeval wait = { .tv_sec = 3, .tv_usec = 0 };
    (void)ioctl(fd, VIDIOC_S_DQBUF_TIMEOUT, &wait);

    struct v4l2_format fmt = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE };
    if (ioctl(fd, VIDIOC_G_FMT, &fmt) != 0) {
        *err_out = "VIDIOC_G_FMT failed";
        goto cleanup;
    }

    int w = (int)fmt.fmt.pix.width;
    int h = (int)fmt.fmt.pix.height;
    uint32_t pixfmt = fmt.fmt.pix.pixelformat;
    if (w <= 0 || h <= 0) {
        *err_out = "invalid camera dimensions";
        goto cleanup;
    }

    jpeg_pixel_format_t src_type;
    if (pixfmt == V4L2_PIX_FMT_YUYV) {
        src_type = JPEG_PIXEL_FORMAT_YCbYCr;
    } else if (pixfmt == V4L2_PIX_FMT_UYVY) {
        src_type = JPEG_PIXEL_FORMAT_CbYCrY;
    } else if (pixfmt == V4L2_PIX_FMT_RGB565X) {
        src_type = JPEG_PIXEL_FORMAT_RGB565_BE;
    } else if (pixfmt == V4L2_PIX_FMT_RGB565) {
        src_type = JPEG_PIXEL_FORMAT_RGB565_LE;
    } else {
        ESP_LOGE(TAG, "unsupported v4l2 pixfmt 0x%08lx", (unsigned long)pixfmt);
        *err_out = "unsupported camera pixel format";
        goto cleanup;
    }

    struct v4l2_requestbuffers req = {
        .count = CAM_BUFFERS,
        .type = V4L2_BUF_TYPE_VIDEO_CAPTURE,
        .memory = V4L2_MEMORY_MMAP,
    };
    if (ioctl(fd, VIDIOC_REQBUFS, &req) != 0) {
        *err_out = "VIDIOC_REQBUFS failed";
        goto cleanup;
    }

    for (int i = 0; i < CAM_BUFFERS; i++) {
        struct v4l2_buffer b = {
            .type = V4L2_BUF_TYPE_VIDEO_CAPTURE,
            .memory = V4L2_MEMORY_MMAP,
            .index = (uint32_t)i,
        };
        if (ioctl(fd, VIDIOC_QUERYBUF, &b) != 0) {
            *err_out = "VIDIOC_QUERYBUF failed";
            goto cleanup;
        }
        maps[i] = mmap(NULL, b.length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, b.m.offset);
        map_lens[i] = b.length;
        if (!maps[i]) {
            *err_out = "mmap failed";
            goto cleanup;
        }
        if (ioctl(fd, VIDIOC_QBUF, &b) != 0) {
            *err_out = "VIDIOC_QBUF failed";
            goto cleanup;
        }
    }

    int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    if (ioctl(fd, VIDIOC_STREAMON, &type) != 0) {
        *err_out = "VIDIOC_STREAMON failed";
        goto cleanup;
    }

    struct v4l2_buffer got = {
        .type = V4L2_BUF_TYPE_VIDEO_CAPTURE,
        .memory = V4L2_MEMORY_MMAP,
    };
    int64_t start = esp_timer_get_time();
    bool have_frame = false;
    while (esp_timer_get_time() - start < CAM_LIMIT_US) {
        if (ioctl(fd, VIDIOC_DQBUF, &got) != 0) {
            *err_out = "VIDIOC_DQBUF timeout";
            goto cleanup;
        }
        bool whole = !(got.flags & V4L2_BUF_FLAG_ERROR) && got.bytesused >= (uint32_t)(w * h * 2);
        if (whole && (esp_timer_get_time() - start) >= CAM_SETTLE_US) {
            have_frame = true;
            break;
        }
        if (ioctl(fd, VIDIOC_QBUF, &got) != 0) {
            *err_out = "VIDIOC_QBUF requeue failed";
            goto cleanup;
        }
    }
    if (!have_frame || got.index >= CAM_BUFFERS || !maps[got.index]) {
        *err_out = "no settled frame from GC0308";
        goto cleanup;
    }

    jpeg_enc_config_t enc_cfg = {
        .width = w,
        .height = h,
        .src_type = src_type,
        .subsampling = JPEG_SUBSAMPLE_420,
        .quality = CAM_QUALITY,
        .rotate = JPEG_ROTATE_0D,
        .task_enable = false,
    };
    if (jpeg_enc_open(&enc_cfg, &jenc) != JPEG_ERR_OK) {
        *err_out = "jpeg_enc_open failed";
        goto cleanup;
    }

    const int out_cap = 150 * 1024;
    jbuf = (uint8_t *)heap_caps_aligned_alloc(128, (size_t)out_cap, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (!jbuf) {
        *err_out = "no PSRAM for JPEG";
        goto cleanup;
    }

    int out_len = 0;
    if (jpeg_enc_process(jenc, (uint8_t *)maps[got.index], (int)(w * h * 2), jbuf, out_cap, &out_len) != JPEG_ERR_OK || out_len <= 0) {
        *err_out = "jpeg_enc_process failed";
        goto cleanup;
    }

    *jpeg_out = jbuf;
    jbuf = NULL;
    *jpeg_len = (size_t)out_len;
    if (width_out) *width_out = w;
    if (height_out) *height_out = h;
    ok = true;

cleanup:
    if (jenc) jpeg_enc_close(jenc);
    if (jbuf) free(jbuf);
    for (int i = 0; i < CAM_BUFFERS; i++) {
        if (maps[i]) munmap(maps[i], map_lens[i]);
    }
    close_dvp(&fd);
    cam_unlock();
    return ok;
}

static void capture_task(void *arg)
{
    cam_req_t *req = (cam_req_t *)arg;
    uint8_t *jpeg = NULL;
    size_t jpeg_len = 0;
    int w = 0, h = 0;
    const char *err = NULL;
    char *b64 = NULL;

    bool ok = capture_jpeg_psram(&jpeg, &jpeg_len, &w, &h, &err);
    if (ok) {
        size_t b64_cap = ((jpeg_len + 2) / 3) * 4 + 4;
        if (b64_cap > CAM_MAX_B64_OUT) {
            ok = false;
            err = "captured JPEG exceeded control message limit";
        } else {
            b64 = (char *)heap_caps_malloc(b64_cap, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
            size_t written = 0;
            if (!b64 || mbedtls_base64_encode((unsigned char *)b64, b64_cap, &written, jpeg, jpeg_len) != 0) {
                ok = false;
                err = "base64 encode failed";
            } else {
                b64[written] = '\0';
                ESP_LOGI(TAG, "captured %dx%d JPEG (%u bytes -> %u b64)", w, h, (unsigned)jpeg_len, (unsigned)written);
            }
        }
    }

    cJSON *result = cJSON_CreateObject();
    cJSON_AddBoolToObject(result, "ok", ok);
    if (ok) {
        cJSON *payload = cJSON_AddObjectToObject(result, "payload");
        cJSON_AddStringToObject(payload, "format", "jpeg-base64");
        cJSON_AddStringToObject(payload, "data_base64", b64);
        cJSON_AddNumberToObject(payload, "width", w);
        cJSON_AddNumberToObject(payload, "height", h);
    } else {
        cJSON *failure = cJSON_AddObjectToObject(result, "error");
        cJSON_AddStringToObject(failure, "code", "camera_capture_failed");
        cJSON_AddStringToObject(failure, "message", err ? err : "camera capture failed");
    }

    free(jpeg);
    free(b64);
    noise_ctrl_send_command_result(req->generation, req->request_id, result);
    free(req);
    vTaskDeleteWithCaps(NULL);
}

bool advp_camera_queue_capture(uint64_t session_generation, const char *request_id)
{
    if (!request_id || strlen(request_id) >= sizeof(((cam_req_t *)0)->request_id)) return false;
    cam_req_t *req = (cam_req_t *)calloc(1, sizeof(*req));
    if (!req) return false;
    req->generation = session_generation;
    strlcpy(req->request_id, request_id, sizeof(req->request_id));
    if (xTaskCreateWithCaps(capture_task, "advp_cam", 8192, req, 4, NULL, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT) != pdPASS) {
        free(req);
        return false;
    }
    return true;
}

static void selftest_task(void *arg)
{
    (void)arg;
    /* Let display, audio self-test, servos, and BLE finish booting first. */
    vTaskDelay(pdMS_TO_TICKS(4500));
    uint8_t *jpeg = NULL;
    size_t len = 0;
    int w = 0, h = 0;
    const char *err = NULL;
    if (capture_jpeg_psram(&jpeg, &len, &w, &h, &err)) {
        ESP_LOGI(TAG, "self-test OK: GC0308 %dx%d -> %u bytes JPEG (camera powered off after probe)",
                 w, h, (unsigned)len);
        free(jpeg);
    } else {
        ESP_LOGW(TAG, "self-test failed: %s", err ? err : "unknown");
    }
    vTaskDeleteWithCaps(NULL);
}

void advp_camera_schedule_selftest(void)
{
    static bool scheduled;
    if (scheduled) return;
    scheduled = true;
    (void)xTaskCreateWithCaps(selftest_task, "advp_cam_test", 8192, NULL, 3, NULL, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
}

#else

bool advp_camera_queue_capture(uint64_t session_generation, const char *request_id)
{
    (void)session_generation;
    (void)request_id;
    return false;
}

void advp_camera_schedule_selftest(void) {}

#endif
