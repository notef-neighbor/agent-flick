/* GATT/HID service layout modeled on the Muse Gadget SDK (esp32/components/muse_gadget_ble/mg_hogp.c,
 * commit 6a1630e), Copyright (c) Meta Platforms, Inc. and affiliates. Licensed under the Apache License,
 * Version 2.0. Modified for AgentFlick. */

#include "advp.h"

#include <stdio.h>
#include <string.h>

#include "esp_app_desc.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "host/ble_gap.h"
#include "host/ble_gatt.h"
#include "host/ble_hs.h"
#include "host/ble_store.h"
#include "host/ble_uuid.h"
#include "nvs.h"
#include "sdkconfig.h"
#include "services/gatt/ble_svc_gatt.h"

#include "ble_server.h"
#include "noise_control.h"

static const char *TAG = "advp.ble";

/* 6e400001-a9e8-4b1b-9c39-6d6f8a3cXXXX, little-endian: the service the Adv Pilot app already looks for. */
#define ADVP_UUID(x) \
    BLE_UUID128_INIT(x, 0x00, 0x3c, 0x8a, 0x6f, 0x6d, 0x39, 0x9c, 0x1b, 0x4b, 0xe8, 0xa9, 0x01, 0x00, 0x40, 0x6e)
static const ble_uuid128_t SVC_UUID = ADVP_UUID(0x00);
static const ble_uuid128_t CMD_UUID = ADVP_UUID(0x01);
static const ble_uuid128_t REPLY_UUID = ADVP_UUID(0x02);
static const ble_uuid128_t STATUS_UUID = ADVP_UUID(0x03);
static const ble_uuid128_t NET_UUID = ADVP_UUID(0x05);

#define CMD_MAX 510   /* the app's lines are at most this long (one ATT long write) */
#define REPORT_MOUSE 1
#define REPORT_KEYBOARD 2
#define REPORT_CONSUMER 3
#define PHONES_MAX 4
#define NVS_NS "advp"

/* The descriptor the phone paired against under the earlier firmware (TinyUSB's mouse, keyboard and consumer
 * templates with report ids 1 to 3), byte for byte: iOS keeps the map it read at pairing. */
static const uint8_t REPORT_MAP[] = {
    0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x85, REPORT_MOUSE, 0x09, 0x01, 0xA1, 0x00,
    0x05, 0x09, 0x19, 0x01, 0x29, 0x05, 0x15, 0x00, 0x25, 0x01, 0x95, 0x05, 0x75, 0x01, 0x81, 0x02,
    0x95, 0x01, 0x75, 0x03, 0x81, 0x01,
    0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x15, 0x81, 0x25, 0x7F, 0x95, 0x02, 0x75, 0x08, 0x81, 0x06,
    0x09, 0x38, 0x15, 0x81, 0x25, 0x7F, 0x95, 0x01, 0x75, 0x08, 0x81, 0x06,
    0x05, 0x0C, 0x0A, 0x38, 0x02, 0x15, 0x81, 0x25, 0x7F, 0x95, 0x01, 0x75, 0x08, 0x81, 0x06,
    0xC0, 0xC0,
    0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x85, REPORT_KEYBOARD,
    0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, 0x95, 0x08, 0x75, 0x01, 0x81, 0x02,
    0x95, 0x01, 0x75, 0x08, 0x81, 0x01,
    0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x95, 0x05, 0x75, 0x01, 0x91, 0x02, 0x95, 0x01, 0x75, 0x03, 0x91, 0x01,
    0x05, 0x07, 0x19, 0x00, 0x2A, 0xFF, 0x00, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x95, 0x06, 0x75, 0x08, 0x81, 0x00,
    0xC0,
    0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0x85, REPORT_CONSUMER,
    0x15, 0x00, 0x26, 0xFF, 0x03, 0x19, 0x00, 0x2A, 0xFF, 0x03, 0x95, 0x01, 0x75, 0x10, 0x81, 0x00,
    0xC0,
};

static uint16_t s_conn = BLE_HS_CONN_HANDLE_NONE;
static uint16_t s_mtu = 23;
static uint16_t s_reply_handle, s_status_handle, s_in_handle[4];
static bool s_reply_sub, s_status_sub, s_in_sub[4];
static bool s_encrypted, s_bonded, s_peer_is_phone;
static ble_addr_t s_phones[PHONES_MAX];
static int s_phone_count = -1;   /* -1: not read from NVS yet */
static int64_t s_enroll_until_us;
static int64_t s_armed_until_us;
static uint8_t s_keyboard_leds;

/* ---- The phones allowed to drive: bonded centrals the owner enrolled from the Cardputer ---- */

static void load_phones(void)
{
    if (s_phone_count >= 0) return;
    s_phone_count = 0;
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READONLY, &h) != ESP_OK) return;
    size_t len = sizeof(s_phones);
    if (nvs_get_blob(h, "phones", s_phones, &len) == ESP_OK) s_phone_count = (int)(len / sizeof(s_phones[0]));
    nvs_close(h);
}

static void save_phones(void)
{
    nvs_handle_t h;
    if (nvs_open(NVS_NS, NVS_READWRITE, &h) != ESP_OK) return;
    if (nvs_set_blob(h, "phones", s_phones, (size_t)s_phone_count * sizeof(s_phones[0])) == ESP_OK) nvs_commit(h);
    nvs_close(h);
}

static bool is_phone(const ble_addr_t *id)
{
    for (int i = 0; i < s_phone_count; i++) {
        if (ble_addr_cmp(&s_phones[i], id) == 0) return true;
    }
    return false;
}

/* A bonded, encrypted central becomes a phone only while the owner holds the window open, or when none is
 * enrolled yet: a second device that bonds later gets no reports and no command link. */
static void note_peer(void)
{
    struct ble_gap_conn_desc d;
    s_encrypted = s_bonded = s_peer_is_phone = false;
    if (s_conn == BLE_HS_CONN_HANDLE_NONE || ble_gap_conn_find(s_conn, &d) != 0) return;
    s_encrypted = d.sec_state.encrypted;
    s_bonded = d.sec_state.bonded;
    if (!s_encrypted || !s_bonded) return;
    load_phones();
    s_peer_is_phone = is_phone(&d.peer_id_addr);
    bool window = s_phone_count == 0 || esp_timer_get_time() < s_enroll_until_us;
    if (!s_peer_is_phone && window && (s_reply_sub || s_status_sub || s_in_sub[REPORT_MOUSE])) {
        if (s_phone_count == PHONES_MAX) memmove(s_phones, s_phones + 1, --s_phone_count * sizeof(s_phones[0]));
        s_phones[s_phone_count++] = d.peer_id_addr;
        save_phones();
        s_peer_is_phone = true;
        ESP_LOGI(TAG, "phone enrolled (%d known)", s_phone_count);
    }
}

static bool trusted(uint16_t conn)
{
    return conn == s_conn && conn != BLE_HS_CONN_HANDLE_NONE && s_encrypted && s_bonded && s_peer_is_phone;
}

void advp_link(advp_link_t *out)
{
    out->connected = s_conn != BLE_HS_CONN_HANDLE_NONE;
    out->encrypted = s_encrypted;
    out->bonded = s_bonded;
    out->app = trusted(s_conn) && s_reply_sub;
    out->hid = trusted(s_conn) && s_in_sub[REPORT_MOUSE];
    out->mtu = s_mtu;
}

void advp_arm(void)
{
    s_armed_until_us = esp_timer_get_time() + (int64_t)CONFIG_ADVPILOT_ARM_SECONDS * 1000000;
}

bool advp_armed(void)
{
#if CONFIG_ADVPILOT_REQUIRE_ARM
    return esp_timer_get_time() < s_armed_until_us;
#else
    return true;
#endif
}

/* ---- Notifications ---- */

static bool notify(uint16_t handle, const void *data, size_t len)
{
    if (s_conn == BLE_HS_CONN_HANDLE_NONE || len + 3 > s_mtu) return false;
    struct os_mbuf *om = ble_hs_mbuf_from_flat(data, (uint16_t)len);
    return om && ble_gatts_notify_custom(s_conn, handle, om) == 0;
}

bool advp_notify_line(const char *line)
{
    return trusted(s_conn) && s_reply_sub && notify(s_reply_handle, line, strlen(line));
}

size_t advp_max_plan_bytes(void)
{
    /* "job " + 8-character id + " " in front of the plan, inside one notification. */
    size_t room = s_mtu > 3 + 13 ? (size_t)s_mtu - 3 - 13 : 0;
    return room < ADVP_PLAN_MAX_BYTES ? room : ADVP_PLAN_MAX_BYTES;
}

static bool hid_send(uint8_t report, const void *data, size_t len)
{
    return trusted(s_conn) && s_in_sub[report] && notify(s_in_handle[report], data, len);
}

bool advp_hid_mouse(uint8_t buttons, int8_t dx, int8_t dy, int8_t wheel, int8_t pan)
{
    uint8_t r[5] = { buttons, (uint8_t)dx, (uint8_t)dy, (uint8_t)wheel, (uint8_t)pan };
    return hid_send(REPORT_MOUSE, r, sizeof(r));
}

bool advp_hid_keyboard(uint8_t modifiers, const uint8_t keys[6])
{
    uint8_t r[8] = { modifiers, 0 };
    memcpy(r + 2, keys, 6);
    return hid_send(REPORT_KEYBOARD, r, sizeof(r));
}

bool advp_hid_consumer(uint16_t usage)
{
    uint8_t r[2] = { (uint8_t)usage, (uint8_t)(usage >> 8) };
    return hid_send(REPORT_CONSUMER, r, sizeof(r));
}

/* ---- Status: what the app's readiness gate reads ("hid":"ok") ---- */

static const char *advp_board_id(void)
{
#if defined(CONFIG_MUSE_BOARD_M5STACK_STACKCHAN)
    return "m5stack-stackchan";
#elif defined(CONFIG_MUSE_BOARD_M5STACK_CORES3)
    return "m5stack-cores3";
#elif defined(CONFIG_MUSE_BOARD_M5STACK_CORE2)
    return "m5stack-core2";
#else
    return "cardputer-adv";
#endif
}

static int build_status(char *out, size_t cap)
{
    advp_link_t link;
    advp_link(&link);
    advp_job_view_t job;
    bool has_job = advp_job_view(NULL, &job) && !job.final;
    /* Under 180 bytes, so it fits one notification at the 185-byte MTU older iPhones grant. */
    return snprintf(out, cap,
                    "{\"fw\":\"%s\",\"proto\":2,\"board\":\"%s\",\"up\":%lld,\"hid\":\"%s\","
                    "\"muse\":\"%s\",\"job\":\"%s\",\"ble\":{\"mtu\":%u}}",
                    esp_app_get_description()->version, advp_board_id(), esp_timer_get_time() / 1000,
                    link.hid ? "ok" : "off", noise_ctrl_session_live() ? "up" : "down", has_job ? job.id : "",
                    (unsigned)s_mtu);
}

static void every_second(void *arg)
{
    (void)arg;
    advp_job_tick();
    if (trusted(s_conn) && s_status_sub) {
        char json[200];
        int n = build_status(json, sizeof(json));
        if (n > 0 && n < (int)sizeof(json)) notify(s_status_handle, json, (size_t)n);
    }
}

/* ---- GATT ---- */

static int append(struct os_mbuf *om, const void *data, size_t len)
{
    return os_mbuf_append(om, data, (uint16_t)len) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
}

static int app_access(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    (void)attr;
    const ble_uuid_t *uuid = ctxt->chr->uuid;
    (void)arg;
    if (ble_uuid_cmp(uuid, &CMD_UUID.u) == 0) {
        char line[CMD_MAX + 1];
        uint16_t len = 0;
        if (ble_hs_mbuf_to_flat(ctxt->om, line, CMD_MAX, &len) != 0) return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
        line[len] = '\0';
        /* A link that is not the enrolled phone gets no answer at all, as before: nothing to probe. */
        if (trusted(conn) && len) advp_queue_app_command(line);
        return 0;
    }
    if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR) return 0;   /* net: nothing to configure */
    if (!trusted(conn)) return append(ctxt->om, "{}", 2);
    if (ble_uuid_cmp(uuid, &STATUS_UUID.u) == 0) {
        char json[200];
        int n = build_status(json, sizeof(json));
        return append(ctxt->om, json, n > 0 && n < (int)sizeof(json) ? (size_t)n : 0);
    }
    static const char net[] = "{\"mode\":\"muse\"}";
    return append(ctxt->om, net, sizeof(net) - 1);
}

typedef struct {
    uint8_t id, type;   /* Report Reference: 1 input, 2 output */
} report_ref_t;
static const report_ref_t REF_MOUSE = { REPORT_MOUSE, 1 }, REF_KEYBOARD = { REPORT_KEYBOARD, 1 },
                          REF_CONSUMER = { REPORT_CONSUMER, 1 }, REF_LEDS = { REPORT_KEYBOARD, 2 };

static int ref_access(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    (void)conn;
    (void)attr;
    return append(ctxt->om, arg, sizeof(report_ref_t));
}

static int report_access(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    (void)conn;
    (void)attr;
    const report_ref_t *ref = arg;
    if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR) {
        uint16_t len = 0;
        return ble_hs_mbuf_to_flat(ctxt->om, &s_keyboard_leds, 1, &len) == 0 ? 0 : BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }
    static const uint8_t zero[8];
    size_t len = ref->type == 2 ? 1 : ref->id == REPORT_MOUSE ? 5 : ref->id == REPORT_KEYBOARD ? 8 : 2;
    return append(ctxt->om, ref->type == 2 ? &s_keyboard_leds : zero, len);
}

static int hid_access(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    (void)conn;
    (void)attr;
    (void)arg;
    if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR) return 0;   /* suspend, protocol mode: report protocol only */
    switch (ble_uuid_u16(ctxt->chr->uuid)) {
    case 0x2A4A: {
        static const uint8_t info[4] = { 0x11, 0x01, 0x00, 0x03 };   /* HID 1.11, as the earlier firmware */
        return append(ctxt->om, info, sizeof(info));
    }
    case 0x2A4B:
        return append(ctxt->om, REPORT_MAP, sizeof(REPORT_MAP));
    case 0x2A4E: {
        static const uint8_t report_protocol = 1;
        return append(ctxt->om, &report_protocol, 1);
    }
    default:
        return BLE_ATT_ERR_UNLIKELY;
    }
}

#define REPORT_REF(r)                                                                           \
    (struct ble_gatt_dsc_def[])                                                                 \
    {                                                                                           \
        { .uuid = BLE_UUID16_DECLARE(0x2908), .att_flags = BLE_ATT_F_READ, .access_cb = ref_access, \
          .arg = (void *)&(r) },                                                                \
        { 0 },                                                                                  \
    }
#define F_INPUT (BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_NOTIFY)

static const struct ble_gatt_svc_def SERVICES[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &SVC_UUID.u,
        .characteristics = (struct ble_gatt_chr_def[]){
            { .uuid = &CMD_UUID.u, .access_cb = app_access,
              .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP | BLE_GATT_CHR_F_WRITE_ENC },
            { .uuid = &REPLY_UUID.u, .access_cb = app_access, .val_handle = &s_reply_handle,
              .flags = BLE_GATT_CHR_F_NOTIFY },
            { .uuid = &STATUS_UUID.u, .access_cb = app_access, .val_handle = &s_status_handle,
              .flags = BLE_GATT_CHR_F_NOTIFY | BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC },
            { .uuid = &NET_UUID.u, .access_cb = app_access,
              .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_ENC },
            { 0 },
        },
    },
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = BLE_UUID16_DECLARE(0x1812),
        .characteristics = (struct ble_gatt_chr_def[]){
            { .uuid = BLE_UUID16_DECLARE(0x2A4A), .access_cb = hid_access, .flags = BLE_GATT_CHR_F_READ },
            { .uuid = BLE_UUID16_DECLARE(0x2A4B), .access_cb = hid_access,
              .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC },
            { .uuid = BLE_UUID16_DECLARE(0x2A4C), .access_cb = hid_access, .flags = BLE_GATT_CHR_F_WRITE_NO_RSP },
            { .uuid = BLE_UUID16_DECLARE(0x2A4E), .access_cb = hid_access,
              .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_WRITE_NO_RSP },
            { .uuid = BLE_UUID16_DECLARE(0x2A4D), .access_cb = report_access, .arg = (void *)&REF_MOUSE,
              .flags = F_INPUT, .val_handle = &s_in_handle[REPORT_MOUSE], .descriptors = REPORT_REF(REF_MOUSE) },
            { .uuid = BLE_UUID16_DECLARE(0x2A4D), .access_cb = report_access, .arg = (void *)&REF_KEYBOARD,
              .flags = F_INPUT, .val_handle = &s_in_handle[REPORT_KEYBOARD], .descriptors = REPORT_REF(REF_KEYBOARD) },
            { .uuid = BLE_UUID16_DECLARE(0x2A4D), .access_cb = report_access, .arg = (void *)&REF_CONSUMER,
              .flags = F_INPUT, .val_handle = &s_in_handle[REPORT_CONSUMER], .descriptors = REPORT_REF(REF_CONSUMER) },
            { .uuid = BLE_UUID16_DECLARE(0x2A4D), .access_cb = report_access, .arg = (void *)&REF_LEDS,
              .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_READ_ENC | BLE_GATT_CHR_F_WRITE |
                       BLE_GATT_CHR_F_WRITE_NO_RSP | BLE_GATT_CHR_F_WRITE_ENC,
              .descriptors = REPORT_REF(REF_LEDS) },
            { 0 },
        },
    },
    { 0 },
};

/* ---- Hooks for Link's BLE server (main/ble_server.h) ---- */

static void configure_host(void)
{
    /* Bonds with both sides' identity keys: an iPhone reconnects from a private address, and only its IRK
     * finds the bond again. The pairing method (passkey on the Wi-Fi build, where Muse's phone setup sets
     * it after this) is left to whoever else shares the host. */
    ble_hs_cfg.sm_bonding = 1;
    ble_hs_cfg.sm_sc = 1;
    ble_hs_cfg.sm_our_key_dist |= BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    ble_hs_cfg.sm_their_key_dist |= BLE_SM_PAIR_KEY_DIST_ENC | BLE_SM_PAIR_KEY_DIST_ID;
    advp_cmd_start();
    advp_camera_schedule_selftest();
    static esp_timer_handle_t timer;
    if (!timer) {
        const esp_timer_create_args_t args = { .callback = every_second, .name = "advp" };
        if (esp_timer_create(&args, &timer) == ESP_OK) esp_timer_start_periodic(timer, 1000000);
    }
}

static int on_gap_event(struct ble_gap_event *ev)
{
    switch (ev->type) {
    case BLE_GAP_EVENT_CONNECT:
        if (ev->connect.status == 0) {
            s_conn = ev->connect.conn_handle;
            s_mtu = 23;
            s_reply_sub = s_status_sub = false;
            memset(s_in_sub, 0, sizeof(s_in_sub));
            note_peer();
        }
        break;
    case BLE_GAP_EVENT_DISCONNECT:
        s_conn = BLE_HS_CONN_HANDLE_NONE;
        s_reply_sub = s_status_sub = false;
        memset(s_in_sub, 0, sizeof(s_in_sub));
        note_peer();
        break;
    case BLE_GAP_EVENT_ENC_CHANGE:
        note_peer();
        if (trusted(s_conn) && s_reply_sub) advp_job_link_ready();
        break;
    case BLE_GAP_EVENT_MTU:
        s_mtu = ev->mtu.value;
        break;
    case BLE_GAP_EVENT_SUBSCRIBE:
        if (ev->subscribe.attr_handle == s_reply_handle) s_reply_sub = ev->subscribe.cur_notify;
        if (ev->subscribe.attr_handle == s_status_handle) s_status_sub = ev->subscribe.cur_notify;
        for (int id = REPORT_MOUSE; id <= REPORT_CONSUMER; id++) {
            if (ev->subscribe.attr_handle == s_in_handle[id]) s_in_sub[id] = ev->subscribe.cur_notify;
        }
        note_peer();
        if (trusted(s_conn) && s_reply_sub) advp_job_link_ready();
        break;
    default:
        break;
    }
    return 0;
}

#if !CONFIG_MUSE_GADGET_BLE_AUDIO
/* Only advertise AdvLink + BLE HID once Muse Wi-Fi pairing is live, so Adv Pilot on the iPhone
 * never hijacks the single BLE connection slot while the user is pairing Stack-Chan in the Muse app. */
static bool wants_advertising(void) { return noise_ctrl_session_live(); }
static uint16_t adv_uuid16(void) { return 0x1812; }
static uint16_t adv_appearance(void) { return 0x03C2; }   /* mouse, as the earlier firmware advertised */
#endif

/* Before app_main: Link's server takes companions only until it starts, and nothing in the SDK calls us. */
__attribute__((constructor)) static void advp_register(void)
{
    static const ble_companion_t companion = {
        .svcs = SERVICES,
        .configure_host = configure_host,
        .on_gap_event = on_gap_event,
#if !CONFIG_MUSE_GADGET_BLE_AUDIO
        /* With musegadgets on, its own advertisement must stay: the Muse app finds the gadget by it. */
        .adv_uuid128 = SVC_UUID.value,
        .wants_advertising = wants_advertising,
        .adv_uuid16 = adv_uuid16,
        .adv_appearance = adv_appearance,
#endif
    };
    ble_server_set_companion(&companion);
}
